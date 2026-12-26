import SwiftUI

/// Settings ▸ AI ▸ Agents, Cra's own tab (Arc has no agents), beside Max: AI agents on this Mac use Cra's tabs through MCP.
/// It was a section at the foot of Advanced, under import and export, and its "Add Cra to an agent" tiles showed only
/// once its switch was on, so people didn't find it (Victor, 1 Dec 2026). Now a band like Max's heads it, a card says
/// whether agents can use Cra and holds the switch, and the agents' cards always show: a click adds Cra to that agent
/// and turns the switch on (MCPAgentInstaller.connect). What agents may do and the agents that asked follow. Victor
/// picked this design from four on 2 Dec 2026.
struct AgentsPane: View {
    let actions: SettingsActions
    @Environment(SidebarStore.self) private var store
    private var server: MCPServer { MCPServer.shared }

    // Kept before body so scripts/settings-index.py indexes these outside any SettingsHeader section.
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
                Text(on ? L10n.tr("Agents can use Cra") : L10n.tr("Agents can’t use Cra yet")).font(.system(size: 17, weight: .semibold))
                if let failure = server.listening.failure {
                    // Why the server couldn't listen, as the switch row used to show it.
                    Text(failure).font(.system(size: 12)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(on ? ((allowed.isEmpty && !server.approvesAgents) ? L10n.tr("Pick your agent below, then ask it to do something in Cra.") : server.lastTool.isEmpty ? L10n.tr("Last tool: none yet") : L10n.tr("Last tool: \(server.lastTool)"))
                            : L10n.tr("Pick your agent below and Cra turns this on."))
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                AgentProfilesLine(model: AgentProfilesModel(store: store, server: server)).padding(.top, 3)
                    .settingsSearchTarget("Profiles agents can access")
                if !allowed.isEmpty {
                    // Each name once, on one line, wrapping to a new row rather than squeezing (MCPAgents.cardNames).
                    let card = MCPAgents.cardNames(allowed)
                    FlowRow(spacing: 6) {
                        ForEach(card.names, id: \.self) { name in
                            agentPill { ArtAgentFace(size: 10, rim: nil); Text(name) }
                        }
                        if card.more > 0 {
                            agentPill { Text(L10n.tr("+\(card.more) more")).foregroundStyle(.secondary) }
                                .help(L10n.tr("Every agent you answered is listed under Agents that asked."))
                        }
                    }
                    .padding(.top, 3)
                }
            }
            Spacer(minLength: 8)
            Toggle(L10n.tr("Allow local agents to control Cra"), isOn: Binding(get: { server.enabled }, set: { server.setEnabled($0) }))
                .toggleStyle(.switch).labelsHidden().padding(.trailing, 6)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(on ? Color.green.opacity(0.06) : Color(nsColor: SettingsPalette.card)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(on ? Color.green.opacity(0.35) : Color.settingsHairline, lineWidth: 1))
    }

    private var guide: some View {
        HStack {
            Spacer()
            Button(L10n.tr("How agents use Cra")) { actions.openURL(AgentsPane.guide) }
                .buttonStyle(.link)
                .font(.system(size: 11))
        }
        .padding(.top, 14)
    }

    var body: some View {
        SettingsScrollView {
            VStack(alignment: .leading, spacing: 0) {
                AgentsBanner()
                VStack(alignment: .leading, spacing: 0) {
                    SettingsBlurb("Let the AI agents you already use, like Claude, Codex and Cursor, work in Cra: they open tabs, read pages and act in them, signed in as you. Pick yours and Cra adds itself to it.")
                        .padding(.top, 20)
                    statusCard.padding(.top, 16)
                    profilesNote
                    SettingsHeader("Connect an agent").padding(.top, 20)
                    SettingsCard { MCPAgentTiles() }
                    SettingsHeader("Command line").padding(.top, 20)
                    SettingsCard { CommandLineRow(server: server) }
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

    private var replArt: some View {
        ArtCanvas(tint: .sky) {
            ArtWindow(tint: .sky, width: 74, height: 48, rows: 4, selected: 1).at(7, 4)
            ArtCard(width: 30, height: 20, corner: 3.5) {
                ArtSymbol(name: "terminal", size: 10, color: ArtTint.sky.ink, weight: .bold)
                    .frame(width: 30, height: 20)
            }
            .at(40, 16)
            ArtAgentFace(size: 9).at(64, 31)
        }
    }

    private func agentPill<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 4) { content() }
            .font(.system(size: 11, weight: .medium))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Capsule().fill(Color.primary.opacity(0.07)))
    }

    /// What a limited choice of profiles agents can access means (Discussion #1183), under the card whose Profiles line
    /// (AgentProfilesLine) makes the choice.
    @ViewBuilder private var profilesNote: some View {
        let access = server.profileAccess
        if access.isLimited && !access.allowsAny(of: [nil] + store.profiles.map(\.id)) {
            SettingsFootnote("Agents can’t use any profile until you choose one.")
        } else if access.isLimited {
            SettingsFootnote("Agents can’t see the other profiles. Claude in Chrome pauses until All Profiles is on.")
        }
    }

    /// JavaScript, history, auto-approval, how long an agent stays on screen and the glow on its page, each with its
    /// picture. They show once the switch is on (SettingsGate, 10 Dec 2026): greyed, eight rows said nothing.
    @ViewBuilder private var access: some View {
        let on = server.enabled
        if !SettingsGate.agentScripts.isOpen(SettingsGate.State(settings: store.settings, localAgents: on)) {
            SettingsFootnote("What agents may do shows here once you allow local agents to control Cra.")
        } else {
        SettingsFeatureCard {
            SettingsSwitchRow("Let agents run JavaScript in pages",
                              detail: "Scripts can read pages, passwords, network bodies, headers and mocks.",
                              isOn: Binding(get: { server.allowsScripts }, set: { server.allowsScripts = $0 }), enabled: on) {
                AgentsArt.scripts
            }
            SettingsCardDivider()
            SettingsSwitchRow("Let agents automate multiple browser actions",
                              detail: "One script can open tabs, fill in forms and save files.",
                              isOn: Binding(get: { server.allowsRepl }, set: { server.allowsRepl = $0 }), enabled: on) {
                replArt
            }
            SettingsCardDivider()
            SettingsSwitchRow("Let agents read your history",
                              detail: "Agents can search your history, not only open tabs.",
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
            SettingsFeatureRow("Close idle agent connections after",
                               detail: "Agents with no open tabs reconnect the next time they use a tool.",
                               picture: { AgentsArt.idleConnection }) {
                Picker(L10n.tr("Close idle agent connections after"), selection: Binding(
                    get: { server.idleConnectionTimeout }, set: { server.idleConnectionTimeout = $0 })) {
                    ForEach(MCPIdleTimeout.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden().fixedSize().disabled(!on)
            }
            SettingsCardDivider()
            // Discussion #862: agents think for seconds between steps.
            SettingsFeatureRow("Keep an agent on screen for",
                               detail: "How long the agent’s cursor and face stay after its last step.",
                               picture: { AgentsArt.linger }) {
                Picker(L10n.tr("Keep an agent on screen for"), selection: Binding(get: { server.linger }, set: { server.linger = $0 })) {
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
            SettingsCardDivider()
            // #1557 (msilikale05): off, agents work out of sight, as before.
            SettingsSwitchRow("Show what agents do",
                              detail: "Pages an agent opens show as tabs, so you can watch it work.",
                              isOn: Binding(get: { server.showsWork }, set: { server.showsWork = $0 }), enabled: on) {
                AgentsArt.showsWork
            } below: {
                if server.showsWork {
                    SettingsInlinePicker(label: "Open them", selection: Binding(get: { server.showsWorkBehind }, set: { server.showsWorkBehind = $0 })) {
                        Text(L10n.tr("In front")).tag(false)
                        Text(L10n.tr("In the background")).tag(true)
                    }
                }
            }
            // Discussion #1123's marks (Toni Biočić), each its own setting, off until turned on: with them off, as before.
            SettingsCardDivider()
            SettingsSwitchRow("Show the pill only on pages the agent works in",
                              detail: "Each page an agent works in gets its own pill.",
                              isOn: Binding(get: { server.pillPerPage }, set: { server.pillPerPage = $0 }), enabled: on) {
                AgentsArt.pillPerPage
            }
            SettingsCardDivider()
            SettingsSwitchRow("Agent card in the sidebar",
                              detail: "A sidebar card shows what the agent is doing. Click it to go there.",
                              isOn: Binding(get: { server.agentCard }, set: { server.agentCard = $0 }), enabled: on) {
                AgentsArt.agentCard
            }
            SettingsCardDivider()
            SettingsFeatureRow("Mark in the sidebar",
                               detail: "How the sidebar marks the tabs an agent works in, besides its face.",
                               picture: { AgentsArt.sidebarMark }) {
                Picker(L10n.tr("Mark in the sidebar"), selection: Binding(get: { server.sidebarMark }, set: { server.sidebarMark = $0 })) {
                    ForEach(MCPAgentPresence.SidebarMark.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden().fixedSize().disabled(!on)
            }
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
                             ? L10n.tr("Forgetting an agent clears its saved answer.")
                             : L10n.tr("An agent you forget asks again the next time it wants to use Cra."))
        }
    }

    /// The tools agents get and what each may reach (docs/mcp.md).
    static let guide = "https://github.com/crabrowser/cra/blob/main/docs/mcp.md"
}

import Foundation

/// An agent the user allowed, or refused, to use Cra over MCP: one per client name and the
/// program that started the bridge (its code-signing team, or its path when unsigned).
public struct MCPAgent: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    /// What the client calls itself in `initialize` ("claude-code"), as the user sees it.
    public var name: String
    /// The app it runs in ("Visual Studio Code", "Terminal"), when one could be found.
    public var via: String
    public var allowed: Bool
    public var decided: Date
    /// Executable path of the launcher process, kept for display even when `id` keys on team ID.
    public var path: String?
    /// Code-signing identifier of the launcher process (e.g. "com.example.tool"), when signed.
    public var signingID: String?

    public init(id: String, name: String, via: String, allowed: Bool, decided: Date,
                path: String? = nil, signingID: String? = nil) {
        self.id = id; self.name = name; self.via = via; self.allowed = allowed; self.decided = decided
        self.path = path; self.signingID = signingID
    }
}

public enum MCPAgentSigner: Equatable, Sendable {
    case team(String)
    case path(String)
    case unknown
}

extension MCPAgent {
    public var signer: MCPAgentSigner { MCPAgents.signer(for: id) }

    public var launcherPath: String? {
        if let path, !path.isEmpty { return path }
        if case .path(let signedPath) = signer { return signedPath }
        return nil
    }

    public var teamID: String? {
        if case .team(let team) = signer { return team }
        return nil
    }
}

public enum MCPAgentAccess: Equatable, Sendable {
    case allow, deny, ask
}

public enum MCPAgents {
    /// The same agent keeps one identity across its updates: a signed launcher by team, so a
    /// new Claude Code version isn't a new agent; an unsigned one by its path.
    public static func identity(clientName: String, signer: String) -> String {
        clientName.lowercased() + "|" + signer
    }

    /// The names on Settings ▸ AI ▸ Agents' status card: the allowed agents, newest answer first, each name once (one agent
    /// run from Terminal, VS Code and node is three identities but one "Claude Code"), at most `limit`, and how many
    /// more there are. The list under "What agents may do" still shows every identity.
    public static func cardNames(_ agents: [MCPAgent], limit: Int = 4) -> (names: [String], more: Int) {
        var seen = Set<String>(), names: [String] = []
        for agent in agents.filter(\.allowed).sorted(by: { $0.decided > $1.decided }) {
            if seen.insert(agent.name.lowercased()).inserted { names.append(agent.name) }
        }
        return (Array(names.prefix(limit)), max(0, names.count - limit))
    }

    /// The user's earlier answer for this identity: true allowed, false refused, nil not asked yet.
    public static func decision(for id: String, in agents: [MCPAgent]) -> Bool? {
        agents.first { $0.id == id }?.allowed
    }

    /// How `MCPServer` handles a connection: unidentified (`unknown`) callers are always refused,
    /// even when `approvesAgents` is on or an older file stored an entry; otherwise remembered
    /// answers win, and new agents are allowed without a prompt only when `approvesAgents` is on.
    public static func access(for id: String, in agents: [MCPAgent], approvesAgents: Bool = false) -> MCPAgentAccess {
        if signer(for: id) == .unknown { return .deny }
        switch decision(for: id, in: agents) {
        case true?: return .allow
        case false?: return .deny
        case nil: return approvesAgents ? .allow : .ask
        }
    }

    /// `agents` with this answer replacing any earlier one for the same identity.
    public static func recording(_ agent: MCPAgent, in agents: [MCPAgent]) -> [MCPAgent] {
        agents.filter { $0.id != agent.id } + [agent]
    }

    /// "claude-code" → "Claude Code": known clients by their product name, others as they come.
    public static func displayName(_ clientName: String) -> String {
        let known = ["claude-code": "Claude Code", "claude-ai": "Claude", "cursor-vscode": "Cursor", "cursor": "Cursor",
                     "codex-mcp-client": "Codex", "codex": "Codex", "visual-studio-code": "VS Code", "windsurf": "Windsurf",
                     "zed": "Zed", "goose": "Goose"]
        let trimmed = String(clientName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        if let name = known[trimmed.lowercased()] { return name }
        return trimmed.isEmpty ? "An agent" : trimmed
    }

    public static func signer(for id: String) -> MCPAgentSigner {
        if id.hasSuffix("|unknown") { return .unknown }
        if let range = id.range(of: "|team:", options: .backwards) {
            let team = String(id[range.upperBound...])
            if !team.isEmpty, !team.contains("|"), !team.contains("/") { return .team(team) }
        }
        if let range = id.range(of: "|path:/", options: .backwards) {
            return .path(String(id[id.index(range.lowerBound, offsetBy: 6)...]))
        }
        return .unknown
    }

    public static func abbreviatePath(_ path: String, homeDirectory: String = NSHomeDirectory()) -> String {
        let home = homeDirectory.count > 1 && homeDirectory.hasSuffix("/") ? String(homeDirectory.dropLast()) : homeDirectory
        guard !home.isEmpty else { return path }
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    private static func normalizedSigningID(_ value: String?) -> String? {
        guard let value, !value.isEmpty, value != "-" else { return nil }
        return value
    }

    public static func launcherDetail(for agent: MCPAgent, homeDirectory: String = NSHomeDirectory()) -> String? {
        if let path = agent.launcherPath { return abbreviatePath(path, homeDirectory: homeDirectory) }
        if let signingID = normalizedSigningID(agent.signingID) { return signingID }
        if let teamID = agent.teamID { return "Team \(teamID)" }
        return nil
    }

    public static func tooltip(for agent: MCPAgent) -> String? {
        var parts: [String] = []
        if let path = agent.launcherPath { parts.append(path) }
        if let signingID = normalizedSigningID(agent.signingID) { parts.append(signingID) }
        if let teamID = agent.teamID { parts.append("Team \(teamID)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    public static func approvalMessage(via: String, path: String?, signingID: String?,
                                       homeDirectory: String = NSHomeDirectory()) -> String {
        let from = via.isEmpty ? "" : " It's asking from \(via)."
        let launcher: String
        if let path, !path.isEmpty {
            launcher = " Started by \(abbreviatePath(path, homeDirectory: homeDirectory))."
        } else if let cleanSigningID = normalizedSigningID(signingID) {
            launcher = " Signed as \(cleanSigningID)."
        } else {
            launcher = ""
        }
        return "While it runs, it can open tabs, read your pages and act in them, signed in as you.\(from)\(launcher) You can take this back in Settings ▸ AI ▸ Agents."
    }

    /// Refreshes display metadata on an existing entry without altering its identity or order.
    /// Returns `nil` when nothing changed so callers avoid redundant disk writes.
    public static func updatingMetadata(for id: String, path: String?, signingID: String?, in agents: [MCPAgent]) -> [MCPAgent]? {
        guard let index = agents.firstIndex(where: { $0.id == id }) else { return nil }
        var updated = agents[index]
        var changed = false
        let cleanPath = path.flatMap { $0.isEmpty ? nil : $0 }
        let cleanSigningID = normalizedSigningID(signingID)
        if let cleanPath, updated.path != cleanPath {
            updated.path = cleanPath
            changed = true
        }
        if let cleanSigningID, updated.signingID != cleanSigningID {
            updated.signingID = cleanSigningID
            changed = true
        }
        guard changed else { return nil }
        var copy = agents
        copy[index] = updated
        return copy
    }
}

/// A quiet agent can still be open (#459). Only release its connection by request.
public enum MCPIdleTimeout: Int, CaseIterable, Codable, Sendable {
    case never = 0, fifteenMinutes = 15, oneHour = 60, fourHours = 240

    public var title: String {
        switch self {
        case .never: L10n.tr("Never")
        case .fifteenMinutes: L10n.tr("15 minutes")
        case .oneHour: L10n.tr("1 hour")
        case .fourHours: L10n.tr("4 hours")
        }
    }

    public func isDue(since lastActivity: Date, now: Date) -> Bool {
        self != .never && now.timeIntervalSince(lastActivity) >= TimeInterval(rawValue * 60)
    }
}

/// `mcp.json` in the data folder: the user's MCP answers, kept with the profile (not in
/// UserDefaults, which a test copy run with CRA_DATA_DIR would share with the installed Cra).
public struct MCPSettings: Codable, Equatable, Sendable {
    /// page_evaluate on (Settings ▸ AI ▸ Agents ▸ Let agents run JavaScript in pages).
    public var allowsScripts = false
    /// history_search on (Settings ▸ AI ▸ Agents ▸ Let agents read your history).
    public var allowsHistory = false
    /// browser_repl on (Settings ▸ AI ▸ Agents ▸ Let agents automate multiple browser actions).
    public var allowsRepl = false
    /// Approve local agents without a confirmation prompt (Settings ▸ AI ▸ Agents ▸ Approve local agents without asking).
    public var approvesAgents = false
    public var agents: [MCPAgent] = []
    public var idleConnectionTimeout: MCPIdleTimeout = .never
    /// How long the agent stays on screen after its last step (Settings ▸ AI ▸ Agents).
    public var linger: MCPAgentPresence.Linger = .standard
    /// The page an agent controls glows softly from its edges (Settings ▸ AI ▸ Agents, MCPAgentPresence.PageGlow).
    /// Arc never had an agent, so it is off until the user turns it on.
    public var pageGlow = false
    /// The pill only over the pages an agent works in, one per page, and nothing over any other (Settings ▸ AI ▸ Agents,
    /// Discussion #1123). Off, as before: one pill per window, its face over the other tabs (#579).
    public var pillPerPage = false
    /// A card at the bottom of the sidebar for each tab an agent works in that isn't on screen, in the player's stack
    /// (Settings ▸ AI ▸ Agents, Discussion #1123).
    public var agentCard = false
    /// What marks the sidebar's tabs and spaces an agent works in (Settings ▸ AI ▸ Agents, Discussion #1123): the face alone
    /// as before, or a ring, a tinted row, or a face on the space as well.
    public var sidebarMark: MCPAgentPresence.SidebarMark = .none
    /// Pages agents open come to the front, as tabs in the sidebar, rather than out of sight (Settings ▸ AI ▸ Agents,
    /// #1557, MCPOpenInView). Off, as before.
    public var showsWork = false
    /// With `showsWork`, those tabs open behind the one the user is on. Off, in front, as before.
    public var showsWorkBehind = false
    /// Settings ▸ AI ▸ Agents ▸ Profiles agents can access (Discussion #1183): All profiles unless the user limits them.
    public var profileAccess = MCPProfileAccess()

    public init(allowsScripts: Bool = false, allowsHistory: Bool = false, allowsRepl: Bool = false, approvesAgents: Bool = false,
                agents: [MCPAgent] = [], linger: MCPAgentPresence.Linger = .standard, pageGlow: Bool = false,
                pillPerPage: Bool = false, agentCard: Bool = false, sidebarMark: MCPAgentPresence.SidebarMark = .none) {
        self.allowsScripts = allowsScripts
        self.allowsHistory = allowsHistory
        self.allowsRepl = allowsRepl
        self.approvesAgents = approvesAgents
        self.agents = agents
        self.linger = linger
        self.pageGlow = pageGlow
        self.pillPerPage = pillPerPage
        self.agentCard = agentCard
        self.sidebarMark = sidebarMark
    }

    enum CodingKeys: String, CodingKey {
        case allowsScripts, allowsHistory, allowsRepl, approvesAgents, agents, lingerSeconds, pageGlow, pillPerPage, agentCard, sidebarMark, showsWork, showsWorkBehind
        case profiles, rememberedProfiles, idleConnectionMinutes
    }

    /// The tools the user's answers leave off.
    public var disabledTools: Set<String> {
        var off: Set<String> = []
        if !allowsScripts {
            off.insert("page_evaluate")
            off.insert("page_mock")
            off.insert("browser_headers")
        }
        if !allowsHistory { off.insert("history_search") }
        if !allowsRepl { off.insert("browser_repl") }
        return off
    }

    /// The `mcp.json` setting key that enables a gated tool, or nil for non-gated tools.
    public static func setting(forDisabledTool tool: String) -> String? {
        switch tool {
        case "page_evaluate", "page_mock", "browser_headers": return "allowsScripts"
        case "history_search": return "allowsHistory"
        case "browser_repl": return "allowsRepl"
        default: return nil
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Each value falls back on its own (#1361): one damaged by hand or by another app threw the whole file away,
        // which reopened limited profiles to agents and forgot every agent. A switch that isn't true or false is off.
        allowsScripts = (try? c.decodeIfPresent(Bool.self, forKey: .allowsScripts)) ?? false
        allowsHistory = (try? c.decodeIfPresent(Bool.self, forKey: .allowsHistory)) ?? false
        allowsRepl = (try? c.decodeIfPresent(Bool.self, forKey: .allowsRepl)) ?? false
        idleConnectionTimeout = (try? c.decode(MCPIdleTimeout.self, forKey: .idleConnectionMinutes)) ?? .never
        let approves = (try? c.decodeIfPresent(Bool.self, forKey: .approvesAgents)) ?? false
        // A damaged agent entry is dropped, the rest kept. It may have been a refusal, so approving unknown agents
        // without asking goes off and that agent is asked again; so does a list that isn't one (Cra always writes one).
        let listed = c.contains(.agents) ? try? c.decode([LenientAgent].self, forKey: .agents) : []
        agents = listed?.compactMap(\.agent) ?? []
        approvesAgents = approves && listed != nil && listed?.contains { $0.agent == nil } == false
        // A file from before the setting, or a number that isn't one of the choices: the standard.
        linger = MCPAgentPresence.Linger(saved: try? c.decodeIfPresent(Int.self, forKey: .lingerSeconds))
        // A file from before the switch, or a value that isn't true or false: off, as it was.
        pageGlow = (try? c.decodeIfPresent(Bool.self, forKey: .pageGlow)) ?? false
        // The same for the marks of Discussion #1123: off, the face alone, as before.
        pillPerPage = (try? c.decodeIfPresent(Bool.self, forKey: .pillPerPage)) ?? false
        agentCard = (try? c.decodeIfPresent(Bool.self, forKey: .agentCard)) ?? false
        sidebarMark = MCPAgentPresence.SidebarMark(saved: try? c.decodeIfPresent(String.self, forKey: .sidebarMark))
        // A file from before #1557's switch: agents work out of sight, as before.
        showsWork = (try? c.decodeIfPresent(Bool.self, forKey: .showsWork)) ?? false
        showsWorkBehind = (try? c.decodeIfPresent(Bool.self, forKey: .showsWorkBehind)) ?? false
        profileAccess = Self.decodeProfileAccess(c)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(allowsScripts, forKey: .allowsScripts)
        try c.encode(allowsHistory, forKey: .allowsHistory)
        try c.encode(allowsRepl, forKey: .allowsRepl)
        try c.encode(approvesAgents, forKey: .approvesAgents)
        try c.encode(agents, forKey: .agents)
        if idleConnectionTimeout != .never { try c.encode(idleConnectionTimeout, forKey: .idleConnectionMinutes) }
        try c.encode(linger.rawValue, forKey: .lingerSeconds)
        try c.encode(pageGlow, forKey: .pageGlow)
        try c.encode(pillPerPage, forKey: .pillPerPage)
        try c.encode(agentCard, forKey: .agentCard)
        try c.encode(sidebarMark.rawValue, forKey: .sidebarMark)
        try c.encode(showsWork, forKey: .showsWork)
        try c.encode(showsWorkBehind, forKey: .showsWorkBehind)
        try encodeProfileAccess(&c)
    }

    /// Missing or unreadable: nothing allowed, so every agent is asked again.
    /// One entry of mcp.json's `agents`, nil when it can't be read.
    private struct LenientAgent: Decodable {
        let agent: MCPAgent?
        init(from decoder: Decoder) throws { agent = try? MCPAgent(from: decoder) }
    }

    public static func decode(_ data: Data?) -> MCPSettings {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return data.flatMap { try? decoder.decode(MCPSettings.self, from: $0) } ?? MCPSettings()
    }

    public func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return (try? encoder.encode(self)) ?? Data()
    }
}

/// Serializes `mcp.json` writes onto a dedicated utility queue so callers never block the main thread on disk.
public final class MCPSettingsWriter: @unchecked Sendable {
    private let queue = DispatchQueue(label: "cra.mcp.settings", qos: .utility)
    private let fileURL: URL
    private let beforeWrite: (@Sendable () -> Void)?

    public init(fileURL: URL, beforeWrite: (@Sendable () -> Void)? = nil) {
        self.fileURL = fileURL
        self.beforeWrite = beforeWrite
    }

    public func enqueue(_ settings: MCPSettings) {
        let url = fileURL
        let hook = beforeWrite
        queue.async {
            hook?()
            try? settings.encoded().write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }

    public func flush() {
        queue.sync {}
    }
}

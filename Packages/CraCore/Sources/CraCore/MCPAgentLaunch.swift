import Foundation

/// An agent can use Cra without the user opening it first. The bridge an agent runs (`Cra --mcp <socket>`) finds no Cra
/// listening, opens the app hidden (not in front, its windows hidden) with `environmentKey` set, and connects once the
/// socket answers. A Cra opened that way quits again when no agent is connected, unless the user has started using it.
/// Allow local agents to control Cra still decides: a Cra with it off opens no socket, so the bridge gives up and that
/// Cra quits again.
public enum MCPAgentLaunch {
    /// Set in the environment of a Cra the bridge opened.
    public static let environmentKey = "CRA_LAUNCHED_BY_AGENT"
    /// How long the bridge waits for the Cra it opened to listen: a cold start with every window to restore.
    public static let connectWait: TimeInterval = 45
    /// How often the bridge tries the socket while it waits.
    public static let retryInterval: TimeInterval = 0.25

    /// The data folder the Cra the bridge opens uses (its CRA_DATA_DIR), nil for that Cra's default one: the bridge's own
    /// CRA_DATA_DIR, else the folder of the socket the bridge was given when that isn't the default folder (an agent set
    /// up for a test copy), since that Cra's socket is in its data folder. `defaultFolder` is where that Cra keeps its
    /// data without CRA_DATA_DIR. Folders compare through symbolic links, as Chromium names its own.
    public static func dataFolder(socketPath: String, defaultFolder: String, environment: [String: String]) -> String? {
        if let own = environment["CRA_DATA_DIR"], !own.isEmpty { return own }
        let folder = (socketPath as NSString).deletingLastPathComponent
        let resolved = { (path: String) in URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path }
        return resolved(folder) == resolved(defaultFolder) ? nil : folder
    }

    /// Whether a failed connection to the socket means no Cra is listening, so opening one may help: there is no socket
    /// file (ENOENT), or nothing accepts on it (ECONNREFUSED, a Cra that quit). Anything else (a path too long, a
    /// socket of another user's) opening Cra wouldn't fix.
    public static func opensCra(afterConnectError code: Int32) -> Bool {
        code == ENOENT || code == ECONNREFUSED
    }

    /// What the bridge does when the socket doesn't answer.
    public enum NoSocket: Equatable, Sendable {
        /// Opening Cra wouldn't help (opensCra): give up with the connection's error.
        case fail
        /// Allow local agents to control Cra is off: give up at once, opening nothing, so the user's windows and tabs
        /// aren't restored behind their back for a socket that never comes.
        case agentsOff
        /// A Cra runs but doesn't listen yet: it is starting, perhaps opened by another agent's bridge. Wait for its
        /// socket (connectWait) rather than give up or open a second one.
        case waitForCra
        /// No Cra runs: open one hidden, then wait for its socket.
        case openCra
    }

    /// The bridge's message when Allow local agents to control Cra is off (NoSocket.agentsOff).
    public static let agentsOffMessage = "Agents are turned off in Cra ▸ Settings ▸ Agents: turn on Allow local agents to control Cra."

    /// What the bridge does after `code` from the socket, with Allow local agents to control Cra `agentsOn` (the saved
    /// setting, which the Cra it would open reads too) and a Cra of this app `craRunning`.
    public static func afterConnectFailed(code: Int32, agentsOn: Bool, craRunning: Bool) -> NoSocket {
        guard opensCra(afterConnectError: code) else { return .fail }
        guard agentsOn else { return .agentsOff }
        return craRunning ? .waitForCra : .openCra
    }
}

/// Whether a Cra the bridge opened (MCPAgentLaunch) quits, and when. It quits a while after the last agent disconnects,
/// so an agent that reconnects at once (Claude Code restarting its MCP servers) finds it still there, and gives the
/// first agent longer, since the user may have to allow it first. It stays once the user does something in it (a click
/// or keypress in a Cra window, Take Over on an agent's pill): it is theirs then. Coming to the front isn't enough,
/// since macOS can hand the front to a hidden app when another one quits, nor is a reopen, which activating a hidden
/// Cra sends from the Dock just as a click on its icon does.
public struct MCPAutoQuit: Equatable, Sendable {
    /// Idle time after the last agent leaves before Cra quits.
    public static let idleGrace: TimeInterval = 15
    /// Idle time before the first agent connects: Cra's Allow / Don't Allow question can wait on the user.
    public static let firstConnectionGrace: TimeInterval = 90
    /// How long a quit held back (a download, a dialog) waits before Cra looks again.
    public static let blockedRetry: TimeInterval = 30

    public let launchedByAgent: Bool
    public private(set) var everConnected = false
    public private(set) var userTookOver = false

    public init(launchedByAgent: Bool) { self.launchedByAgent = launchedByAgent }

    /// An agent connected.
    public mutating func connected() { everConnected = true }
    /// The user did something in Cra: clicked or typed in one of its windows, or took over from an agent.
    public mutating func userActed() { userTookOver = true }

    public enum Plan: Equatable, Sendable {
        case stay
        case quit(after: TimeInterval)
    }

    /// What to do with `clients` agents connected.
    public func plan(clients: Int) -> Plan {
        guard launchedByAgent, !userTookOver, clients == 0 else { return .stay }
        return .quit(after: everConnected ? Self.idleGrace : Self.firstConnectionGrace)
    }

    /// What holds back a quit that is due, in words for the log; nil when Cra can quit now. A download would be
    /// cancelled and a dialog would go unanswered, so Cra waits (`blockedRetry`) and looks again.
    public static func blocker(downloadsRunning: Bool, dialogOpen: Bool) -> String? {
        if downloadsRunning { return "a download is in progress" }
        if dialogOpen { return "a dialog is open" }
        return nil
    }
}

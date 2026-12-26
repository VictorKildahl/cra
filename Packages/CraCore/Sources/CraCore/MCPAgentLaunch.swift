import Foundation

/// An agent can use Cra without the user opening it first. The bridge an agent runs (`Cra --mcp <socket>`) finds no Cra
/// listening, opens the app hidden (not in front, its windows hidden) with `environmentKey` set, and connects once the
/// socket answers. A Cra opened that way quits again when no agent is connected, unless the user has started using it.
/// Allow local agents to control Cra still decides: a Cra with it off opens no socket, so the bridge gives up and that
/// Cra quits again.
public enum MCPAgentLaunch {
    /// Set in the environment of a Cra the bridge opened.
    public static let environmentKey = "CRA_LAUNCHED_BY_AGENT"
    /// Set to 1 in a bridge's environment, it opens no Cra and gives up with the connection's error (afterConnectFailed),
    /// whatever Allow local agents to control Cra says: build.sh's sandbox check (scripts/check-mcp-bridge-launch.sh) runs a
    /// fresh build's bridge on a socket nobody listens on. In that sandbox `open --env` drops CRA_DATA_DIR, so the Cra it
    /// opened came up on the user's own data folder beside their Cra ("Cra could not start Chromium" after every build), and
    /// on CI, with agents off, the bridge's agents-off answer failed the check (7 Dec 2026).
    public static let noOpenKey = "CRA_MCP_NO_OPEN"
    /// How long the bridge waits for the Cra it opened to listen: a cold start with every window to restore.
    public static let connectWait: TimeInterval = 45
    /// How long after the Cra it was connected to closed the bridge waits for it to come back before it opens one (#2567):
    /// a Cra that restarts into an update is gone while the update is put in place, and a hidden copy opened then would
    /// take its data folder. Part of connectWait, not on top of it.
    public static let returnWait: TimeInterval = 20
    /// How long the bridge looks at a Cra that closed its connection before it takes the close as meant (closedOnPurpose):
    /// a Cra that crashed closes its connections a moment before it is gone, with its socket's file still there.
    public static let closeCheck: TimeInterval = 2

    /// Whether Cra closed the agent's connection because the user ended it (Take Over, ⌘., Forget, an agent no longer
    /// allowed), not because Cra went away (#2567). Then the bridge ends with it, so the agent can't come back by its next
    /// call. A Cra that quits, or stops taking agents, removes its socket before it closes any connection.
    /// `sameSocket`: the socket file is the one the bridge connected to; `running`: so is the process behind it.
    public static func closedOnPurpose(sameSocket: Bool, running: Bool) -> Bool { sameSocket && running }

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

    /// The running copies of this app, as they bear on the data folder the bridge wants. Copies with other data folders
    /// (CRA_DATA_DIR: a test copy, another session's build) are independent and never answer this folder's socket.
    public enum Copies: Equatable, Sendable {
        /// No copy of this app runs.
        case none
        /// A copy runs on the folder the bridge wants.
        case thisFolder
        /// Copies run, each on another data folder.
        case otherFoldersOnly
    }

    /// Which copies run (`running`: each one's data folder, nil for the default one) for the folder the bridge wants
    /// (`wanted`, nil for the default one, as dataFolder gives it). Folders compare through symbolic links.
    public static func copies(running: [String?], wanted: String?, defaultFolder: String) -> Copies {
        guard !running.isEmpty else { return .none }
        let resolved = { (path: String?) in URL(fileURLWithPath: path ?? defaultFolder).standardizedFileURL.resolvingSymlinksInPath().path }
        let target = resolved(wanted)
        return running.contains { resolved($0) == target } ? .thisFolder : .otherFoldersOnly
    }

    /// The data folder a running copy uses, from its environment: its CRA_DATA_DIR, nil for the default one.
    public static func runningDataFolder(environment: [String: String]) -> String? {
        guard let folder = environment["CRA_DATA_DIR"], !folder.isEmpty else { return nil }
        return folder
    }

    /// The environment in a process's KERN_PROCARGS2 buffer: argc (a 32-bit int), the executable's path, NUL padding,
    /// argc arguments, then the environment's NAME=value strings, each NUL-terminated, up to an empty one or the end.
    public static func environment(procargs bytes: [UInt8]) -> [String: String] {
        guard bytes.count >= 4 else { return [:] }
        let argc = Int(UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24)
        var i = 4
        while i < bytes.count, bytes[i] != 0 { i += 1 }  // the executable's path
        while i < bytes.count, bytes[i] == 0 { i += 1 }  // its padding
        var arguments = 0
        while i < bytes.count, arguments < argc {
            while i < bytes.count, bytes[i] != 0 { i += 1 }
            i += 1
            arguments += 1
        }
        var environment: [String: String] = [:]
        while i < bytes.count {
            let start = i
            while i < bytes.count, bytes[i] != 0 { i += 1 }
            if i == start { break }
            let entry = String(decoding: bytes[start..<i], as: UTF8.self)
            if let equals = entry.firstIndex(of: "=") {
                environment[String(entry[..<equals])] = String(entry[entry.index(after: equals)...])
            }
            i += 1
        }
        return environment
    }

    /// What the bridge does when the socket doesn't answer.
    public enum NoSocket: Equatable, Sendable {
        /// Opening Cra wouldn't help (opensCra): give up with the connection's error.
        case fail
        /// Allow local agents to control Cra is off: give up at once, opening nothing, so the user's windows and tabs
        /// aren't restored behind their back for a socket that never comes.
        case agentsOff
        /// A copy on this data folder runs but doesn't listen yet: it is starting, perhaps opened by another agent's
        /// bridge. Wait for its socket (connectWait) rather than give up or open a second one.
        case waitForCra
        /// No copy runs on this data folder: open one hidden, then wait for its socket. `newCopy` when copies on other
        /// folders run: Launch Services would hand the request to one of those (`open -n`).
        case openCra(newCopy: Bool)
        /// No copy runs on this data folder, but the one this bridge was connected to closed just now and may be
        /// restarting: wait this long for its socket, then ask again (returnWait).
        case waitForReturn(TimeInterval)
    }

    /// What `/usr/bin/open` is given for `cra <file-or-url>`: the app this command belongs to, in front, with `urls`. It
    /// goes to the copy that runs. Launch Services doesn't know data folders and picks any running copy of the app, so
    /// with copies on other folders (`othersRun`) it starts one more (`-n`): the page's own Cra when none runs on this
    /// folder, else one that gets `urls` on its command line, hands them to the Cra that holds the folder (Chromium's
    /// process singleton) and ends. That way takes web, file and cra:// addresses only (bridge.mm's Relaunch): a shared
    /// boost goes to the copy macOS picks, which asks before it adds it. A copy it starts gets the data folder and nothing
    /// else of the terminal's environment.
    public static func openArguments(bundle: String, dataFolder: String?, copies: Copies, othersRun: Bool, urls: [URL]) -> [String] {
        let handsOver = othersRun && copies == .thisFolder
            && urls.allSatisfy { ["http", "https", "file", "cra"].contains($0.scheme?.lowercased() ?? "") }
        var arguments = handsOver || copies == .otherFoldersOnly ? ["-n"] : []
        if let dataFolder { arguments += ["--env", "CRA_DATA_DIR=" + dataFolder] }
        return arguments + ["-a", bundle] + (handsOver ? ["--args"] : []) + urls.map(\.absoluteString)
    }

    /// Whether a copy runs on another data folder than `wanted` (`copies`' arguments), beside this folder's or alone.
    public static func othersRun(running: [String?], wanted: String?, defaultFolder: String) -> Bool {
        running.contains { copies(running: [$0], wanted: wanted, defaultFolder: defaultFolder) == .otherFoldersOnly }
    }

    /// Whether Cra comes to the front once it has launched. Not when an agent's bridge opened it (`environment` has
    /// environmentKey): the bridge opens it hidden and in the background, and activating it unhid it, so an agent that
    /// only started had Cra's window in plain view (#1570). Nor when it is `measured` in the background (a scenario, a
    /// benchmark) or restarted into an update (`autoUpdate`) while the user was away.
    public static func activatesAtLaunch(environment: [String: String], measured: Bool, autoUpdate: Bool,
                                         headless: Bool = false) -> Bool {
        !headless && environment[environmentKey] != "1" && !measured && !autoUpdate
    }

    /// The environment Cra restarts itself with (AppDelegate.relaunch keeps it for a copy on its own data folder):
    /// without the agent's mark, so a copy an agent opened, restarted into an update or after an import, comes back as
    /// the user's, in front and not quitting when no agent is connected.
    public static func relaunchEnvironment(_ environment: [String: String]) -> [String: String] {
        environment.filter { $0.key != environmentKey }
    }

    /// The bridge's message when Allow local agents to control Cra is off (NoSocket.agentsOff).
    public static let agentsOffMessage = "Agents are turned off in Cra ▸ Settings ▸ AI ▸ Agents: turn on Allow local agents to control Cra."

    /// The bridge's message when it couldn't reach the running Cra for another reason. It sent people to an Advanced
    /// pane that 0.1.71's Settings no longer has (MetaMmodern, #1559): the switch is under AI ▸ Agents.
    public static func unavailableMessage(_ error: String) -> String {
        "Cra MCP is unavailable. Check Cra ▸ Settings ▸ AI ▸ Agents ▸ Allow local agents to control Cra in the running browser. \(error)"
    }

    /// What the bridge does after `code` from the socket, with Allow local agents to control Cra `agentsOn` (the saved
    /// setting, which the Cra it would open reads too), the copies of this app that run (`copies`) and the bridge's
    /// `environment` (noOpenKey). `closedAgo`: how long ago the Cra this bridge was connected to closed, nil for none.
    public static func afterConnectFailed(code: Int32, agentsOn: Bool, copies: Copies,
                                          environment: [String: String] = [:], closedAgo: TimeInterval? = nil) -> NoSocket {
        guard opensCra(afterConnectError: code), environment[noOpenKey] != "1" else { return .fail }
        guard agentsOn else { return .agentsOff }
        if copies != .thisFolder, let closedAgo, closedAgo < returnWait { return .waitForReturn(returnWait - max(0, closedAgo)) }
        switch copies {
        case .thisFolder: return .waitForCra
        case .none: return .openCra(newCopy: false)
        case .otherFoldersOnly: return .openCra(newCopy: true)
        }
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

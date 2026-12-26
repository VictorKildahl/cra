import AppKit
import Observation

/// Settings ▸ AI ▸ Agents: adds Cra to an agent's MCP settings with one click
/// (MCPAgentSetup decides what goes in each file; this reads and writes them).
@MainActor @Observable
final class MCPAgentInstaller {
    private(set) var states: [String: MCPEntryState] = [:]

    /// What the last click did, said under the tiles.
    private(set) var message = ""

    private(set) var messageIsError = false

    @ObservationIgnored private var icons: [String: NSImage] = [:]

    @ObservationIgnored private var installed: [String: Bool] = [:]

    /// The home folder whose agent settings Cra edits. CRA_AGENT_CONFIG_HOME points a test copy
    /// at a made-up one, so trying the tiles never touches the real agents.
    private let home: URL = ProcessInfo.processInfo.environment["CRA_AGENT_CONFIG_HOME"]
        .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.homeDirectoryForCurrentUser
}

extension MCPAgentInstaller {
    static let shared = MCPAgentInstaller()

    /// The development build adds itself as "cra-dev", next to the installed Cra.
    var entry: MCPServerEntry {
        MCPServerEntry(name: Bundle.main.bundleIdentifier == "dk.kildahl.cra.dev" ? "cra-dev" : "cra",
                       command: Bundle.main.executablePath ?? "",
                       args: ["--mcp", AppPaths.file("mcp.sock").path])
    }

    func refresh() {
        let entry = entry
        installed = [:]
        for agent in MCPAgentSetup.agents {
            let files = targets(agent)
            states[agent.id] = MCPAgentSetup.combined(files.map {
                MCPAgentSetup.state(of: entry, in: try? Data(contentsOf: url($0)), format: $0.format)
            })
        }
    }

    func state(_ agent: MCPAgentApp) -> MCPEntryState { states[agent.id] ?? .absent }

    /// A tile's click: Cra goes into the agent's settings, and if Allow local agents to control Cra was off it turns
    /// on, so the agent finds Cra listening instead of "Connection closed" (the tiles showed only with the switch on
    /// before Settings ▸ AI ▸ Agents had its own tab, 1 Dec 2026). A failed add leaves the switch as it was.
    func connect(_ agent: MCPAgentApp) {
        guard add(agent) else { return }
        let server = MCPServer.shared
        guard !server.enabled else { return }
        server.setEnabled(true)
        if server.enabled {
            say(message + " " + L10n.tr("Allow local agents to control Cra is on now."))
        } else {
            let why = server.listening.failure ?? L10n.tr("Off")
            say(L10n.tr("Cra is added to \(agent.name), but it couldn’t start listening for agents: \(why)"), error: true)
        }
    }

    /// Cra in the agent's settings; false, with the reason said, when a file couldn't be changed.
    @discardableResult
    func add(_ agent: MCPAgentApp) -> Bool {
        let entry = entry
        var added = false
        do {
            for file in targets(agent) {
                try edit(file) { try MCPAgentSetup.adding(entry, to: $0, format: file.format) }
            }
            var sentences = [L10n.tr("Cra is added to \(agent.name)."), L10n.lookup(agent.afterAdding)]
            if !MCPServer.shared.approvesAgents { sentences.append(L10n.tr("Cra asks before it’s used the first time.")) }
            say(sentences.joined(separator: " "))
            added = true
        } catch let failure as Failure {
            say(L10n.tr("Cra couldn’t change \(failure.path), so it left the file as it was. Copy the configuration and add it by hand."), error: true)
        } catch {
            say(L10n.tr("Cra couldn’t add itself to \(agent.name): \(error.localizedDescription)"), error: true)
        }
        refresh()
        return added
    }

    func remove(_ agent: MCPAgentApp) {
        let name = entry.name
        do {
            for file in targets(agent) where FileManager.default.fileExists(atPath: url(file).path) {
                try edit(file) { try MCPAgentSetup.removing(name, from: $0, format: file.format) }
            }
            say(L10n.tr("Cra is removed from \(agent.name)."))
        } catch let failure as Failure {
            say(L10n.tr("Cra couldn’t change \(failure.path), so it left the file as it was."), error: true)
        } catch {
            say(L10n.tr("Cra couldn’t remove itself from \(agent.name): \(error.localizedDescription)"), error: true)
        }
        refresh()
    }

    func reveal(_ agent: MCPAgentApp) {
        let urls = targets(agent).map(url).filter { FileManager.default.fileExists(atPath: $0.path) }
        if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
    }

    /// The agent's app or the folder its CLI keeps, so tiles for agents not on this Mac are off.
    func isInstalled(_ agent: MCPAgentApp) -> Bool {
        if let known = installed[agent.id] { return known }
        let found = appURL(agent) != nil || agent.markers.contains { FileManager.default.fileExists(atPath: home.appendingPathComponent($0).path) }
        installed[agent.id] = found
        return found
    }

    /// The agent's own app icon; nil for a CLI with no app (the tile draws a terminal).
    func icon(_ agent: MCPAgentApp) -> NSImage? {
        if let icon = icons[agent.id] { return icon }
        guard let app = appURL(agent) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: app.path)
        icons[agent.id] = icon
        return icon
    }

    // MARK: Files

    private struct Failure: Error { let path: String }

    private func targets(_ agent: MCPAgentApp) -> [MCPConfigFile] {
        MCPAgentSetup.targets(for: agent) { folder in
            var isFolder: ObjCBool = false
            return FileManager.default.fileExists(atPath: home.appendingPathComponent(folder).path, isDirectory: &isFolder) && isFolder.boolValue
        }
    }

    /// The file itself when the path is a link (dotfiles kept in a repo), so it stays a link.
    private func url(_ file: MCPConfigFile) -> URL {
        home.appendingPathComponent(file.path).resolvingSymlinksInPath()
    }

    /// Reads, changes and writes one file atomically, keeping its permissions (Claude Code's
    /// file is the owner's only); a new file is the owner's only too.
    private func edit(_ file: MCPConfigFile, _ change: (Data?) throws -> Data) throws {
        let url = url(file)
        let shown = "~/" + file.path
        let manager = FileManager.default
        let existing = manager.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
        let updated: Data
        do { updated = try change(existing) } catch { throw Failure(path: shown) }
        if updated == existing { return }
        var info = stat()
        let mode: mode_t = stat(url.path, &info) == 0 ? mode_t(info.st_mode & 0o777) : 0o600
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.writeAtomically(updated, to: url, mode: mode)
    }

    /// Writes `data` to a temp file beside `url` with `mode` applied before renaming it into place,
    /// so `url` is never exposed with default permissions (for example `0o644` before a chmod).
    static func writeAtomically(_ data: Data, to url: URL, mode: mode_t) throws {
        let sanitizedMode = mode & 0o777
        let temp = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        let fd = open(temp.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, sanitizedMode)
        guard fd >= 0 else { throw posixError(errno) }

        var fdOpen = true
        var tempCreated = true
        defer {
            if fdOpen { _ = close(fd) }
            if tempCreated { _ = unlink(temp.path) }
        }

        if let error = writeAll(data, to: fd) { throw error }
        guard fchmod(fd, sanitizedMode) == 0 else { throw posixError(errno) }
        guard fsync(fd) == 0 else { throw posixError(errno) }
        fdOpen = false
        guard close(fd) == 0 else { throw posixError(errno) }
        guard rename(temp.path, url.path) == 0 else { throw posixError(errno) }
        tempCreated = false
    }

    private static func writeAll(_ data: Data, to fd: Int32) -> POSIXError? {
        data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress, !bytes.isEmpty else { return nil }
            var offset = 0
            while offset < bytes.count {
                let n = Darwin.write(fd, base + offset, bytes.count - offset)
                if n < 0 {
                    if errno == EINTR { continue }
                    return posixError(errno)
                }
                if n == 0 { return POSIXError(.EIO) }
                offset += n
            }
            return nil
        }
    }

    private static func posixError(_ code: Int32) -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }

    private func appURL(_ agent: MCPAgentApp) -> URL? {
        for id in agent.bundleIDs {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return url }
        }
        let folders = [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
        for name in agent.apps {
            for folder in folders {
                let url = folder.appendingPathComponent(name + ".app")
                if FileManager.default.fileExists(atPath: url.path) { return url }
            }
        }
        return nil
    }

    private func say(_ text: String, error: Bool = false) {
        message = text
        messageIsError = error
    }
}

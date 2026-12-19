import Foundation

/// Settings ▸ AI ▸ Agents ▸ Command line and `cra install`: writes `~/.local/bin/cra` and the skill into each agent's
/// skills folder (MCPCommandLineInstall decides what and where). Foundation only: `Cra --cli install` runs it before
/// AppKit starts.
enum MCPCommandLineSetup {
    /// The home folder whose agents get the skill. CRA_AGENT_CONFIG_HOME points a test copy at a made-up one, as the
    /// agent tiles do (MCPAgentInstaller).
    static var home: URL {
        ProcessInfo.processInfo.environment["CRA_AGENT_CONFIG_HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser
    }

    /// cra, or cra-dev for the development build.
    static var command: String { MCPCommandLineInstall.commandName(bundleIdentifier: Bundle.main.bundleIdentifier) }
    static var executable: String { Bundle.main.executablePath ?? CommandLine.arguments[0] }
    /// Path to the bundled native `CraCLI` helper when present beside `Cra`, nil in standalone test harnesses.
    static var cliExecutable: String? {
        let candidate = URL(fileURLWithPath: executable).deletingLastPathComponent()
            .appendingPathComponent(MCPCommandLineInstall.cliHelperName).path
        var info = stat()
        guard lstat(candidate, &info) == 0, info.st_mode & S_IFMT == S_IFREG, access(candidate, X_OK) == 0 else { return nil }
        return candidate
    }
    static var skill: String { MCPCommandLine.skill(command: command) }

    struct Report: Equatable {
        var ok: Bool
        var message: String
    }

    private static var scriptURL: URL { home.appendingPathComponent(MCPCommandLineInstall.binFolder).appendingPathComponent(command) }

    private static func skillFolders() -> [MCPCommandLineInstall.SkillFolder] {
        MCPCommandLineInstall.skillFolders(command: command) { FileManager.default.fileExists(atPath: home.appendingPathComponent($0).path) }
    }

    private static func commandEntryState() -> MCPEntryState {
        if let cli = cliExecutable {
            return MCPCommandLineInstall.commandState(symlinkTarget: symlinkTarget(scriptURL),
                                                      fileContents: regularFileContents(scriptURL),
                                                      cliExecutable: cli)
        }
        return MCPCommandLineInstall.scriptState(contents(scriptURL), executable: executable)
    }

    /// The command and its skills as one state: current only when everything is this Cra's.
    static func state() -> MCPEntryState {
        let cmd = commandEntryState()
        let skills = skillFolders().map {
            MCPCommandLineInstall.skillState(contents(home.appendingPathComponent($0.path).appendingPathComponent("SKILL.md")), skill: skill)
        }
        return MCPCommandLineInstall.combined([cmd] + skills)
    }

    /// At launch: the installed command follows this Cra when the Cra it ran is gone (MCPCommandLineInstall.repoints),
    /// and skills Cra wrote are brought to this version's while the command runs this Cra. Nothing missing is added and
    /// nothing someone else wrote is touched. Ardia keeps its `ardia` link and skill current the same way.
    static func refresh(testCopy: Bool) {
        let ownHome = ProcessInfo.processInfo.environment["CRA_AGENT_CONFIG_HOME"] != nil
        guard MCPCommandLineInstall.refreshesAtLaunch(testCopy: testCopy, ownHome: ownHome) else { return }
        if let cli = cliExecutable {
            if MCPCommandLineInstall.repointsCommand(symlinkTarget: symlinkTarget(scriptURL),
                                                     fileContents: regularFileContents(scriptURL),
                                                     cliExecutable: cli, appExecutable: executable,
                                                     exists: { FileManager.default.fileExists(atPath: $0) }) {
                _ = replaceSymlink(scriptURL, target: cli)
            }
        } else if MCPCommandLineInstall.repoints(contents(scriptURL), executable: executable, exists: { FileManager.default.fileExists(atPath: $0) }) {
            _ = replace(scriptURL, with: MCPCommandLineInstall.script(executable: executable), mode: 0o755)
        }
        guard commandEntryState() == .current else { return }
        for folder in skillFolders() {
            let file = home.appendingPathComponent(folder.path).appendingPathComponent("SKILL.md")
            if MCPCommandLineInstall.skillState(contents(file), skill: skill) == .outdated { _ = replace(file, with: skill, mode: 0o644) }
        }
    }

    /// Writes what is missing or outdated, leaving files that aren't Cra's alone, and says what it did.
    /// Pass `agentsEnabled: false` from `cra install` to remind the user to turn on local agents without changing the setting.
    static func install(agentsEnabled: Bool? = nil) -> Report {
        var done: [String] = [], left: [String] = []
        let shown = { (url: URL) in url.path.replacingOccurrences(of: home.path, with: "~") }
        switch commandEntryState() {
        case .unreadable:
            left.append("\(shown(scriptURL)) is another program, so Cra left it")
        case .current:
            done.append(shown(scriptURL))
        case .absent, .outdated:
            let wrote = cliExecutable.map { replaceSymlink(scriptURL, target: $0) }
                ?? replace(scriptURL, with: MCPCommandLineInstall.script(executable: executable), mode: 0o755)
            if wrote {
                done.append(shown(scriptURL))
            } else {
                left.append("Cra couldn’t write \(shown(scriptURL))")
            }
        }
        var agents: [String] = []
        for folder in skillFolders() {
            let file = home.appendingPathComponent(folder.path).appendingPathComponent("SKILL.md")
            switch MCPCommandLineInstall.skillState(contents(file), skill: skill) {
            case .unreadable:
                left.append("\(shown(file.deletingLastPathComponent())) is another skill, so Cra left it")
            case .current:
                agents.append(folder.agent)
            case .absent, .outdated:
                if replace(file, with: skill, mode: 0o644) { agents.append(folder.agent) } else { left.append("Cra couldn’t write \(shown(file))") }
            }
        }
        var message = done.isEmpty ? "" : "Installed \(done.joined(separator: ", "))"
        if !agents.isEmpty {
            message += (message.isEmpty ? "Installed" : " and") + " the skill for " + ListFormatter.localizedString(byJoining: agents) + "."
        } else if !message.isEmpty {
            message += "."
        }
        if !left.isEmpty { message += (message.isEmpty ? "" : " ") + left.joined(separator: ". ") + "." }
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let bin = home.appendingPathComponent(MCPCommandLineInstall.binFolder).path
        if !done.isEmpty, !path.split(separator: ":").contains(Substring(bin)) {
            message += " If your shell can’t find \(command), add ~/\(MCPCommandLineInstall.binFolder) to your PATH."
        }
        let ok = left.isEmpty
        if ok, agentsEnabled == false {
            message += (message.isEmpty ? "" : "\n")
                + "Local agents are off in Cra. Turn on Settings ▸ AI ▸ Agents ▸ Allow local agents to control Cra before using \(command)."
        }
        return Report(ok: ok, message: message)
    }

    /// A file's bytes, nil when it doesn't exist. A link counts as someone else's file: it is read as itself.
    private static func contents(_ url: URL) -> Data? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        guard info.st_mode & S_IFMT == S_IFREG else { return Data("not a file".utf8) }
        return try? Data(contentsOf: url)
    }

    /// Symlink destination when `url` is a symbolic link, nil otherwise.
    private static func symlinkTarget(_ url: URL) -> String? {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFLNK else { return nil }
        return try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)
    }

    /// Regular file bytes when `url` exists and is not a symlink; non-regular entries return a sentinel so they are left alone.
    private static func regularFileContents(_ url: URL) -> Data? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        guard info.st_mode & S_IFMT == S_IFREG else { return Data("not a file".utf8) }
        return try? Data(contentsOf: url)
    }

    /// Atomically replaces `url` with a symbolic link to `target`, never writing through an existing link.
    private static func replaceSymlink(_ url: URL, target: String) -> Bool {
        let folder = url.deletingLastPathComponent()
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch { return false }
        let temporary = folder.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString.prefix(8))")
        guard symlink(target, temporary.path) == 0 else { return false }
        guard rename(temporary.path, url.path) == 0 else { unlink(temporary.path); return false }
        return true
    }

    /// Writes a new file next to `url` and renames it over it, so a link there is replaced, never written through.
    private static func replace(_ url: URL, with text: String, mode: mode_t) -> Bool {
        let folder = url.deletingLastPathComponent()
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch { return false }
        let temporary = folder.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString.prefix(8))")
        let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, mode)
        guard fd >= 0 else { return false }
        let data = Data(text.utf8)
        let written = data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        let ok = written == data.count && fchmod(fd, mode) == 0
        close(fd)
        guard ok, rename(temporary.path, url.path) == 0 else { unlink(temporary.path); return false }
        return true
    }
}

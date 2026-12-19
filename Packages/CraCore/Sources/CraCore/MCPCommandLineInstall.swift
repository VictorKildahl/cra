import Foundation

/// Settings ▸ AI ▸ Agents ▸ Command line and `cra install`: what goes where. `~/.local/bin/cra` is a two-line script that
/// runs this Cra with `--cli` (agents' shells don't load aliases, so the alias docs/mcp.md gave didn't reach them), and
/// the skill (MCPCommandLine.skill) goes into each agent's skills folder. Ardia keeps `~/.local/bin/ardia` linked the
/// same way. Files someone else wrote, with no marker of ours, are left alone.
public enum MCPCommandLineInstall {
    /// The script's second line: ours, so Cra may rewrite it.
    public static let scriptMarker = "# Written by Cra (Settings ▸ AI ▸ Agents ▸ Command line). Cra rewrites this file."
    /// Earlier markers written by older Cra versions, still recognized as ours so Cra upgrades them cleanly.
    public static let legacyScriptMarkers: [String] = [
        "# Written by Cra (Settings ▸ Agents ▸ Command line). Cra rewrites this file.",
    ]
    /// The skill's first line after its front matter.
    public static let skillMarker = "<!-- Written by Cra."

    /// Whether `text` carries the current or a legacy Cra script marker.
    public static func hasScriptMarker(_ text: String) -> Bool {
        text.contains(scriptMarker) || legacyScriptMarkers.contains { text.contains($0) }
    }

    /// The folder the command goes in, under the home folder.
    public static let binFolder = ".local/bin"

    /// cra, or cra-dev for the development build, so the two never replace each other.
    public static func commandName(bundleIdentifier: String?) -> String {
        bundleIdentifier?.hasSuffix(".dev") == true ? "cra-dev" : "cra"
    }

    public static func script(executable: String) -> String {
        let quoted = "'" + executable.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return "#!/bin/sh\n\(scriptMarker)\nexec \(quoted) --cli \"$@\"\n"
    }

    /// The command on disk: absent, current (runs this Cra), outdated (ours, another location or older marker) or unreadable (not ours).
    public static func scriptState(_ existing: Data?, executable: String) -> MCPEntryState {
        guard let existing else { return .absent }
        let text = String(decoding: existing, as: UTF8.self)
        if text == script(executable: executable) { return .current }
        return hasScriptMarker(text) ? .outdated : .unreadable
    }

    /// The Cra a script of ours runs, nil for a file that isn't ours.
    public static func target(of script: Data) -> String? {
        let text = String(decoding: script, as: UTF8.self)
        guard hasScriptMarker(text), let line = text.split(separator: "\n").first(where: { $0.hasPrefix("exec '") }),
              line.hasSuffix(" --cli \"$@\"") else { return nil }
        let quoted = line.dropFirst("exec ".count).dropLast(" --cli \"$@\"".count)
        guard quoted.hasPrefix("'"), quoted.hasSuffix("'"), quoted.count >= 2 else { return nil }
        return String(quoted.dropFirst().dropLast()).replacingOccurrences(of: "'\\''", with: "'")
    }

    /// At launch: whether this Cra rewrites the installed command. Only a script of ours whose Cra is gone (moved,
    /// renamed, deleted) or that already targets this executable with an older marker, so a second copy (a build from
    /// a worktree, an older Cra) never takes the command over.
    public static func repoints(_ script: Data?, executable: String, exists: (String) -> Bool) -> Bool {
        guard let script, scriptState(script, executable: executable) == .outdated, let target = target(of: script) else { return false }
        return target == executable || !exists(target)
    }

    /// Name of the native zero-framework CLI helper bundled alongside `Cra` inside `Contents/MacOS/`.
    public static let cliHelperName = "CraCLI"

    /// Whether a symlink destination belongs to a Cra app bundle's native CLI helper.
    public static func isCraCLITarget(_ destination: String) -> Bool {
        destination.hasSuffix("/Contents/MacOS/\(cliHelperName)")
    }

    /// State of `~/.local/bin/cra` when the native `CraCLI` helper is available alongside `Cra`:
    /// a symlink pointing to `cliExecutable` is `.current`; a symlink to another `CraCLI` or any Cra shell script
    /// is `.outdated` (upgraded cleanly); anything else is `.unreadable` (left alone).
    public static func commandState(symlinkTarget: String?, fileContents: Data?, cliExecutable: String) -> MCPEntryState {
        if let symlinkTarget {
            if symlinkTarget == cliExecutable { return .current }
            return isCraCLITarget(symlinkTarget) ? .outdated : .unreadable
        }
        guard let fileContents else { return .absent }
        let text = String(decoding: fileContents, as: UTF8.self)
        return hasScriptMarker(text) ? .outdated : .unreadable
    }

    /// At launch: whether this Cra upgrades or repoints an installed command to `cliExecutable`.
    /// Upgrades a legacy shell script that targeted `appExecutable` (or a vanished Cra), and repoints a dangling
    /// `CraCLI` symlink without hijacking another live copy.
    public static func repointsCommand(symlinkTarget: String?, fileContents: Data?,
                                       cliExecutable: String, appExecutable: String,
                                       exists: (String) -> Bool) -> Bool {
        guard commandState(symlinkTarget: symlinkTarget, fileContents: fileContents, cliExecutable: cliExecutable) == .outdated else {
            return false
        }
        if let symlinkTarget {
            return !exists(symlinkTarget)
        }
        guard let fileContents, let scriptTarget = target(of: fileContents) else { return false }
        return scriptTarget == appExecutable || !exists(scriptTarget)
    }

    /// A test copy refreshes nothing at launch, unless its agents' home is a made-up one (CRA_AGENT_CONFIG_HOME).
    public static func refreshesAtLaunch(testCopy: Bool, ownHome: Bool) -> Bool { !testCopy || ownHome }

    /// Where a skill goes, relative to the home folder.
    public struct SkillFolder: Equatable {
        public let agent: String
        public let path: String
    }

    /// The skills folders of the agents on this Mac (`present` says whether a folder under home exists): Claude Code
    /// reads ~/.claude/skills, Cursor ~/.cursor/skills, Codex and the other agents of the open format ~/.agents/skills.
    /// With none of them, ~/.agents/skills.
    public static func skillFolders(command: String, present: (String) -> Bool) -> [SkillFolder] {
        var folders: [SkillFolder] = []
        if present(".claude") { folders.append(SkillFolder(agent: "Claude Code", path: ".claude/skills/\(command)")) }
        if present(".cursor") { folders.append(SkillFolder(agent: "Cursor", path: ".cursor/skills/\(command)")) }
        if present(".codex") { folders.append(SkillFolder(agent: "Codex", path: ".agents/skills/\(command)")) }
        if present(".agents"), !folders.contains(where: { $0.path.hasPrefix(".agents/") }) {
            folders.append(SkillFolder(agent: "Agents", path: ".agents/skills/\(command)"))
        }
        return folders.isEmpty ? [SkillFolder(agent: "Agents", path: ".agents/skills/\(command)")] : folders
    }

    /// A SKILL.md on disk: absent, current, outdated (ours, another version) or unreadable (someone else's skill).
    public static func skillState(_ existing: Data?, skill: String) -> MCPEntryState {
        guard let existing else { return .absent }
        let text = String(decoding: existing, as: UTF8.self)
        if text == skill { return .current }
        return text.contains(skillMarker) ? .outdated : .unreadable
    }

    /// The states of the command and each skill as one: current only when all are.
    public static func combined(_ states: [MCPEntryState]) -> MCPEntryState {
        if states.allSatisfy({ $0 == .current }) { return .current }
        if states.allSatisfy({ $0 == .absent }) { return .absent }
        return states.contains(.unreadable) ? .unreadable : .outdated
    }
}

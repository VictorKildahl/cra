import Foundation

/// Settings ▸ Advanced ▸ Allow local agents to control Cra is one value for three things: the switch, which shows
/// whether Cra's MCP listener runs; the saved setting; and Claude Code's native messaging host, which Cra links from the
/// saved setting (KnownNativeHosts.claudeCode). Cra saved what the switch asked for before the listener started, so a
/// listener that failed (a socket path that's too long) left the switch off, the setting on and Claude Code linked: a
/// click on the switch only tried to start the listener again, and nothing took the link away. The setting is now saved
/// on only once the listener runs, at launch too, and each change of it links again.
public struct LocalAgentsSwitch: Sendable {
    /// What Cra saves and links from, and what the switch shows: on only while the listener runs.
    public let saved: Bool
    /// The saved value changed, so Cra links its native messaging hosts again: Claude Code's comes or goes, and when it
    /// goes, the helpers it had running end (KnownNativeHosts.helpersToEnd).
    public let relinks: Bool

    /// The switch asked for `asked` (at launch, the saved value) while `wasSaved` was saved, and the listener, started
    /// only when asked for, is `listening` or failed to start.
    public static func after(asked: Bool, listening: Bool, wasSaved: Bool) -> LocalAgentsSwitch {
        let saved = asked && listening
        return LocalAgentsSwitch(saved: saved, relinks: saved != wasSaved)
    }
}

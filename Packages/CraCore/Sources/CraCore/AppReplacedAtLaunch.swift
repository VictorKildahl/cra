import Foundation

/// A Cra whose app was replaced while it started (an update installing as it is opened, `brew reinstall`): its binary
/// is already running, but its engine's versioned folder (Cra Framework.framework/Versions/<chrome>) has lost its
/// files, and Chrome stopped on its checks on that folder (crash-app-replaced-at-launch, a crash report from 1.0.1).
/// Before Chrome starts, Cra looks at the file Chrome reads first. When it's gone, Cra waits for the copy that
/// replaces it, opens that one and quits; the helpers' side is the engine's (crash-helper-app-replaced).
public enum AppReplacedAtLaunch {
    public enum Step: Equatable, Sendable {
        /// The engine is whole: Chrome starts.
        case start
        /// Look again in a moment.
        case wait
        /// The app at Cra's place is whole again: open it, and quit this one.
        case reopen
        /// Quit without starting Chrome.
        case quit
    }

    /// How long a Cra whose engine went away waits for the copy that replaces it.
    public static let patience: TimeInterval = 30
    /// How often it looks.
    public static let interval: TimeInterval = 0.25
    /// Set on the Cra this one opens: a copy that finds its engine gone again quits instead of opening another.
    public static let reopenedKey = "CRA_REOPENED_AFTER_REPLACE"

    /// What a starting Cra does, from whether its own engine's files are there.
    public static func atLaunch(engineWhole: Bool, reopened: Bool) -> Step {
        if engineWhole { return .start }
        return reopened ? .quit : .wait
    }

    /// While it waits: the app at Cra's place is opened once it is whole, even when it has the same Chrome as the
    /// engine that went away (that engine's files are the new copy's now, not this binary's).
    public static func whileWaiting(installedWhole: Bool, waited: TimeInterval) -> Step {
        if installedWhole { return .reopen }
        return waited < patience ? .wait : .quit
    }

    /// The file Chrome reads first from an engine's versioned folder (ICU's data, InitializeICU) in an app's
    /// Contents/Frameworks folder: `version` names the folder (Versions/<chrome>), nil the one Current points to.
    public static func engineData(frameworks: String, framework: String, version: String?) -> String {
        "\(frameworks)/\(framework).framework/Versions/\(version ?? "Current")/Resources/icudtl.dat"
    }
}

import Foundation

/// The first launch of a new Cra waits 2–3 s before any of its code runs: macOS checks a bundle
/// it hasn't run before (Gatekeeper's evaluation in syspolicyd), and every update is such a bundle.
/// Running the staged update once, hidden, with `CRA_PREWARM=1` (main.swift exits on its first
/// line) pays that check while nobody waits, and the next real launch of those files skips it.
/// Each Chromium helper app inside the bundle (GPU, Renderer, Plugin, Alerts, the plain one) is a
/// program of its own that macOS checks on its first start, so they run too: the main program alone
/// took a fresh copy's first launch from 3.5 to 2.1 s, with the helpers to 0.6 s, the same as a copy
/// that had run before (12 Nov 2026, Cra 0.1.41 from /Applications, M2 Max).
/// The check's result can be dropped again on a busy Mac, so the copy runs again while the update
/// waits to be installed.
///
/// macOS keeps that result on each file, not on its code: a clone of a checked copy, the same bytes
/// in new files, is checked again (7 Dec 2026). The warm-up works because Sparkle moves the very files
/// that ran into /Applications. A refusal travels the same way: helpers of installed updates couldn't
/// load Cra Framework, which macOS had refused while it was still in Sparkle's staging folder (the
/// refusal still named that folder), and the main program stopped on a framework it couldn't open
/// (crash-update-relaunch-library-denied, crash reports from 0.1.50 to 0.1.67).
/// The main program links Cra Framework weakly, so a refused framework didn't stop the warm-up's run:
/// it now exits with `frameworkRefusedStatus`, and a run that didn't end warm has its staged copy
/// replaced by a fresh clone before Sparkle installs it, so no refusal is carried into the app.
public enum UpdatePrewarm {
    /// The environment variable that makes Cra exit at the top of main.swift.
    public static let environmentKey = "CRA_PREWARM"
    /// How often a waiting update runs again. A warm copy exits in ~50 ms.
    public static let interval: TimeInterval = 20 * 60
    /// A run that hasn't exited by then is stopped (a cold check takes a few seconds).
    public static let timeout: TimeInterval = 60

    /// The exit status of a warm-up run whose Cra Framework didn't load (main.swift).
    public static let frameworkRefusedStatus: Int32 = 3

    /// How a run of the staged copy ended.
    public enum Outcome: String, Equatable, Sendable {
        /// Exited at the top of main.swift with its framework loaded: macOS has checked these files.
        case warm
        /// macOS refused Cra Framework in the staged copy.
        case refused
        /// Stopped by a signal, the timeout's or anyone's, before it exited.
        case stopped
        /// Exited with another status.
        case failed
    }

    public static func outcome(exited: Bool, status: Int32) -> Outcome {
        guard exited else { return .stopped }
        switch status {
        case 0: return .warm
        case frameworkRefusedStatus: return .refused
        default: return .failed
        }
    }

    /// Whether the staged files are replaced by fresh ones (the same bytes, files macOS hasn't
    /// judged) before Sparkle installs them: after anything but a warm run, since whatever macOS
    /// decided about those files would go to /Applications with them.
    public static func renewsFiles(after outcome: Outcome) -> Bool {
        outcome != .warm
    }

    /// A copy of Cra Sparkle extracted: where it is, its version and when it was written.
    public struct Candidate: Equatable, Sendable {
        public var path: String
        public var version: String?
        public var bundleID: String?
        public var modified: Date
        public init(path: String, version: String?, bundleID: String?, modified: Date) {
            self.path = path
            self.version = version
            self.bundleID = bundleID
            self.modified = modified
        }
    }

    /// The staged copy of `version` with this bundle id, the newest when Sparkle left several.
    /// Sparkle names the update by its CFBundleVersion (`versionString`); the short version is
    /// accepted too, since Cra's releases use the same string for both.
    public static func pick(_ candidates: [Candidate], version: String, bundleID: String) -> Candidate? {
        candidates
            .filter { $0.bundleID == bundleID && $0.version == version }
            .max { $0.modified < $1.modified }
    }

    /// Where the helper apps are inside the app bundle: in Cra Framework, as Chrome keeps them.
    public static let helpersFolder = "Contents/Frameworks/Cra Framework.framework/Versions/Current/Helpers"

    /// What a helper is run with: Chrome prints its version and exits, once macOS has let the helper load Cra
    /// Framework. Without it a helper started on its own would start a browser. One macOS refuses the framework
    /// dies before that, so its run doesn't end warm.
    public static let helperArguments = ["--version"]

    /// The helper programs to run after the main one, as paths inside the app bundle, from the names in
    /// `helpersFolder`: every "<name> Helper….app", as Contents/MacOS/<its name>. They were looked for in
    /// Contents/Frameworks, where CEF had them, so on Chrome's framework none ran and a refusal only the helpers
    /// met was installed with the update (crash-update-relaunch-library-denied, 1.0.1).
    public static func helperExecutables(helpersEntries: [String]) -> [String] {
        helpersEntries
            .filter { $0.hasSuffix(".app") && $0.contains("Helper") }
            .sorted()
            .map { "\(helpersFolder)/\($0)/Contents/MacOS/\(String($0.dropLast(4)))" }
    }

    /// Whether a waiting update should run again now.
    public static func isDue(lastRun: Date?, now: Date) -> Bool {
        guard let lastRun else { return true }
        return now.timeIntervalSince(lastRun) >= interval
    }
}

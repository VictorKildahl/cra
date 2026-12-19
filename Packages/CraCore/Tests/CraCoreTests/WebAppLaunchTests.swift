import CraCore
import Foundation
import Testing

/// A site installed as an app, opened while Cra is quit: its launcher (Chrome's app shim) starts Cra the way Chrome's
/// starts Chrome, with --no-startup-window, and only the app's window comes up (#2072).
struct WebAppLaunchTests {
    /// What Chrome's app shim (AppShimController::FindOrLaunchChrome) gives the browser it starts.
    static let launcherArguments = ["/Applications/Cra.app/Contents/MacOS/Cra",
                                    "--user-data-dir=/Users/me/Library/Application Support/Cra/Chromium",
                                    "--no-startup-window"]

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2072"))
    func aWebAppsLauncherStartsCraWithoutItsBrowserWindows() {
        #expect(WebAppLaunch.startedByLauncher(arguments: Self.launcherArguments))
        let launch = LaunchStart.launch(firstRun: false, automaticUpdate: false, withLinks: false,
                                        byWebApp: WebAppLaunch.startedByLauncher(arguments: Self.launcherArguments))
        #expect(launch == .forWebApp)
        #expect(!LaunchStart.showsBrowserWindows(launch), "Safari's and Chrome's web apps open only the app's window")
        #expect(!LaunchStart.startsOnNewTab(enabled: true, launch: launch), "no window, so no command bar either")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2072"))
    func everyOtherStartShowsTheWindows() {
        #expect(!WebAppLaunch.startedByLauncher(arguments: ["/Applications/Cra.app/Contents/MacOS/Cra"]))
        // Finder, the Dock and `open` add -psn_… on older macOS, a scenario adds Chromium switches of its own.
        #expect(!WebAppLaunch.startedByLauncher(arguments: ["Cra", "-psn_0_12345", "--force-device-scale-factor=2"]))
        for launch in [LaunchStart.Launch.opened, .forLink, .automaticUpdate, .firstRun] {
            #expect(LaunchStart.showsBrowserWindows(launch))
        }
        #expect(LaunchStart.launch(firstRun: false, automaticUpdate: false, withLinks: false, byWebApp: false) == .opened)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2072"))
    func aLinkOrOnboardingStillShowsAWindow() {
        // A link that came with the launch shows its tab; a first run (no data, so no web app either) its onboarding.
        #expect(LaunchStart.launch(firstRun: false, automaticUpdate: false, withLinks: true, byWebApp: true) == .forLink)
        #expect(LaunchStart.launch(firstRun: true, automaticUpdate: false, withLinks: false, byWebApp: true) == .firstRun)
        // A restart into an update carries the session on, windows and all.
        #expect(LaunchStart.launch(firstRun: false, automaticUpdate: true, withLinks: false, byWebApp: true) == .automaticUpdate)
    }

    // The launcher names the data folder its app belongs to (--user-data-dir, Cra's Chromium folder in it). A copy of
    // Cra on a folder of its own (CRA_DATA_DIR: a test copy, a second Cra) that a web app's launcher starts again came
    // up on the default folder: another Cra's data, under that Cra's profile lock.

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2072"))
    func aLauncherOfACopyOnItsOwnFolderBringsItBackOnThatFolder() {
        let args = ["Cra", "--user-data-dir=/tmp/copy/Chromium", "--no-startup-window"]
        #expect(WebAppLaunch.dataFolder(arguments: args, environment: [:], defaultFolder: "/Users/me/Library/Application Support/Cra")
                == "/tmp/copy")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2072"))
    func theDefaultFolderAndAnOwnFolderStayAsTheyAre() {
        let defaultFolder = "/Users/me/Library/Application Support/Cra"
        #expect(WebAppLaunch.dataFolder(arguments: Self.launcherArguments, environment: [:], defaultFolder: defaultFolder) == nil)
        // CRA_DATA_DIR given: that is the folder.
        #expect(WebAppLaunch.dataFolder(arguments: ["Cra", "--user-data-dir=/tmp/copy/Chromium"],
                                        environment: ["CRA_DATA_DIR": "/tmp/mine"], defaultFolder: defaultFolder) == nil)
        // No switch, or one that isn't a Cra data folder's Chromium folder (a bench's own Chromium switch).
        #expect(WebAppLaunch.dataFolder(arguments: ["Cra"], environment: [:], defaultFolder: defaultFolder) == nil)
        #expect(WebAppLaunch.dataFolder(arguments: ["Cra", "--user-data-dir=/tmp/profile"], environment: [:],
                                        defaultFolder: defaultFolder) == nil)
        #expect(WebAppLaunch.dataFolder(arguments: ["Cra", "--user-data-dir="], environment: [:], defaultFolder: defaultFolder) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2072"))
    func theDefaultFolderThroughASymbolicLinkIsStillTheDefault() throws {
        // A data folder moved to another disk with a link left in its place (#906): Chromium, and so the launcher,
        // names the folder the link leads to.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("webapp-launch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let real = root.appendingPathComponent("Moved/Cra")
        try FileManager.default.createDirectory(at: real.appendingPathComponent("Chromium"), withIntermediateDirectories: true)
        let link = root.appendingPathComponent("Cra")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let args = ["Cra", "--user-data-dir=" + real.appendingPathComponent("Chromium").resolvingSymlinksInPath().path]
        #expect(WebAppLaunch.dataFolder(arguments: args, environment: [:], defaultFolder: link.path) == nil)
    }
}

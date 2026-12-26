import CraCore
import Foundation
import Testing

/// Headless Chromium launches (`--headless`, `--headless=new`), `--no-first-run`, and external `--user-data-dir`
/// isolation so automation tools do not flood the Dock, play first-launch onboarding, open windows, or steal focus.
struct HeadlessLaunchTests {
    static let headlessCases: [([String], Bool)] = [
        (["/Applications/Cra.app/Contents/MacOS/Cra", "--headless"], true),
        (["Cra", "--headless=new"], true),
        (["Cra", "--headless=NEW"], true),
        (["Cra", "--headless=old"], true),
        (["Cra", "--headless=chrome"], true),
        (["Cra", "--headless="], true),
        (["Cra", "--remote-debugging-port=9222", "--headless=new", "about:blank"], true),
        (["Cra", "--headless=false"], true),
        (["Cra", "--headless=0"], true),
        (["Cra", "-headless"], true),
        (["Cra", " --headless=new"], true),
        (["Cra", "\t--headless\n"], true),
        (["Cra", " -- ", "--headless"], false),
        (["Cra", "--headless-shell"], false),
        (["Cra", "--", "--headless=new"], false),
        (["Cra", "https://example.com/--headless"], false),
        (["--headless"], false),
        (["Cra"], false),
        ([], false),
    ]

    static let firstRunCases: [([String], Bool)] = [
        (["Cra", "--no-first-run"], true),
        (["Cra", "--headless=new"], true),
        (["Cra", "--headless=new", "--no-first-run"], true),
        (["Cra", "--no-first-run-extra"], false),
        (["Cra", "--", "--no-first-run"], false),
        (["Cra"], false),
    ]

    @Test(.bug("https://github.com/crabrowser/cra/issues/2658"), arguments: headlessCases)
    func detectsHeadlessSwitch(arguments: [String], expected: Bool) {
        #expect(HeadlessLaunch.isHeadless(arguments: arguments) == expected)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2658"), arguments: firstRunCases)
    func skipsFirstRunForNoFirstRunAndHeadless(arguments: [String], expected: Bool) {
        #expect(HeadlessLaunch.skipsFirstRun(arguments: arguments) == expected)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2658"))
    func onboardingContractPreservesNormalFirstRunAndSkipsForFlags() {
        #expect(HeadlessLaunch.needsOnboarding(hasSeenImportPrompt: false, tabCount: 0, arguments: ["Cra"]))
        #expect(HeadlessLaunch.needsOnboarding(hasSeenImportPrompt: false, tabCount: 2, arguments: ["Cra"]))
        #expect(!HeadlessLaunch.needsOnboarding(hasSeenImportPrompt: true, tabCount: 0, arguments: ["Cra"]))
        #expect(!HeadlessLaunch.needsOnboarding(hasSeenImportPrompt: false, tabCount: 3, arguments: ["Cra"]))
        #expect(!HeadlessLaunch.needsOnboarding(hasSeenImportPrompt: false, tabCount: 0, arguments: ["Cra", "--no-first-run"]))
        #expect(!HeadlessLaunch.needsOnboarding(hasSeenImportPrompt: false, tabCount: 0, arguments: ["Cra", "--headless=new"]))
        #expect(!HeadlessLaunch.needsOnboarding(hasSeenImportPrompt: false, tabCount: 0,
                                                arguments: ["Cra", "--headless=new", "--no-first-run"]))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2658"))
    func activationPolicyStaysProhibitedInHeadless() {
        #expect(HeadlessLaunch.activationPolicyAtLaunch(headless: true, startedByAppLauncher: false) == .prohibited)
        #expect(HeadlessLaunch.activationPolicyAtLaunch(headless: true, startedByAppLauncher: true) == .prohibited)
        #expect(HeadlessLaunch.activationPolicyAtLaunch(headless: false, startedByAppLauncher: true) == .accessory)
        #expect(HeadlessLaunch.activationPolicyAtLaunch(headless: false, startedByAppLauncher: false) == .regular)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2658"))
    func desktopServicesStayOffInHeadless() {
        #expect(!HeadlessLaunch.enablesDesktopServices(headless: true))
        #expect(HeadlessLaunch.enablesDesktopServices(headless: false))
        #expect(!HeadlessLaunch.dropsExtensionStartUpPages(headless: true))
        #expect(HeadlessLaunch.dropsExtensionStartUpPages(headless: false))
        #expect(!HeadlessLaunch.promptsOrStaysOnQuit(headless: true))
        #expect(HeadlessLaunch.promptsOrStaysOnQuit(headless: false))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2658"))
    func startupFailureNeverShowsModalOrActivatesInHeadless() {
        #expect(HeadlessLaunch.startupFailureAction(headless: true, anotherInstanceWasNotified: false) == .exitQuietly(code: 1))
        #expect(HeadlessLaunch.startupFailureAction(headless: true, anotherInstanceWasNotified: true) == .exitQuietly(code: 1))
        #expect(HeadlessLaunch.startupFailureAction(headless: false, anotherInstanceWasNotified: true) == .activateOtherInstanceAndExit)
        #expect(HeadlessLaunch.startupFailureAction(headless: false, anotherInstanceWasNotified: false) == .showModalAndExit)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2658"))
    func chromiumUserDataDirUsesExplicitPathDirectly() {
        #expect(HeadlessLaunch.chromiumUserDataDir(arguments: ["Cra", "--headless=new", "--user-data-dir=/tmp/pw-profile"])
                == "/tmp/pw-profile")
        #expect(HeadlessLaunch.chromiumUserDataDir(arguments: ["Cra", "--user-data-dir=/tmp/pw-profile/"])
                == "/tmp/pw-profile")
        #expect(HeadlessLaunch.chromiumUserDataDir(arguments: ["Cra", "--user-data-dir=/tmp/first", "--user-data-dir=/tmp/second"])
                == "/tmp/second")
        #expect(HeadlessLaunch.chromiumUserDataDir(arguments: ["Cra", "--user-data-dir=/tmp/copy/Chromium"])
                == "/tmp/copy/Chromium")
        #expect(HeadlessLaunch.chromiumUserDataDir(arguments: ["Cra", "--user-data-dir="]) == nil)
        #expect(HeadlessLaunch.chromiumUserDataDir(arguments: ["Cra", "--", "--user-data-dir=/tmp/ignored"]) == nil)
        #expect(HeadlessLaunch.chromiumUserDataDir(arguments: ["Cra"]) == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2658"))
    func externalUserDataDirIsolatesDataFolder() throws {
        let defaultFolder = "/var/tmp/cra-default-support"
        #expect(HeadlessLaunch.dataFolder(arguments: ["Cra", "--headless=new", "--user-data-dir=/tmp/pw-profile"],
                                          environment: [:], defaultFolder: defaultFolder) == "/tmp/pw-profile/.cra")
        #expect(HeadlessLaunch.dataFolder(arguments: ["Cra", "--user-data-dir=/tmp/headed-profile"],
                                          environment: [:], defaultFolder: defaultFolder) == "/tmp/headed-profile/.cra")
        #expect(HeadlessLaunch.dataFolder(arguments: ["Cra", "--user-data-dir=/tmp/first", "--user-data-dir=/tmp/second"],
                                          environment: [:], defaultFolder: defaultFolder) == "/tmp/second/.cra")
        #expect(HeadlessLaunch.dataFolder(arguments: ["Cra", "--user-data-dir=/tmp/copy/Chromium"],
                                          environment: [:], defaultFolder: defaultFolder) == "/tmp/copy")
        #expect(HeadlessLaunch.dataFolder(arguments: ["Cra", "--user-data-dir=/Chromium"],
                                          environment: [:], defaultFolder: defaultFolder) == "/Chromium/.cra")
        #expect(HeadlessLaunch.dataFolder(arguments: ["Cra", "--user-data-dir=/tmp/pw-profile"],
                                          environment: ["CRA_DATA_DIR": ""], defaultFolder: defaultFolder) == "/tmp/pw-profile/.cra")
        #expect(HeadlessLaunch.dataFolder(arguments: ["Cra", "--user-data-dir=/tmp/pw-profile"],
                                          environment: ["CRA_DATA_DIR": "/tmp/explicit"], defaultFolder: defaultFolder) == nil)
        #expect(HeadlessLaunch.dataFolder(arguments: ["Cra", "--user-data-dir=" + defaultFolder],
                                          environment: [:], defaultFolder: defaultFolder) == defaultFolder + "/.cra")
        #expect(HeadlessLaunch.dataFolder(arguments: ["Cra", "--user-data-dir=" + defaultFolder + "/Chromium"],
                                          environment: [:], defaultFolder: defaultFolder) == nil)
        #expect(HeadlessLaunch.dataFolder(arguments: ["Cra", "--user-data-dir="],
                                          environment: [:], defaultFolder: defaultFolder) == nil)
        #expect(HeadlessLaunch.dataFolder(arguments: ["Cra", "--", "--user-data-dir=/tmp/ignored"],
                                          environment: [:], defaultFolder: defaultFolder) == nil)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("headless-launch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let real = root.appendingPathComponent("Moved/Cra")
        try FileManager.default.createDirectory(at: real.appendingPathComponent("Chromium"), withIntermediateDirectories: true)
        let link = root.appendingPathComponent("Cra")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let args = ["Cra", "--user-data-dir=" + real.appendingPathComponent("Chromium").resolvingSymlinksInPath().path]
        #expect(HeadlessLaunch.dataFolder(arguments: args, environment: [:], defaultFolder: link.path) == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2658"))
    func headlessLaunchIsDistinctFromWebAppAndNeverActivates() {
        let launch = LaunchStart.launch(firstRun: true, automaticUpdate: true, withLinks: true, byWebApp: true, headless: true)
        #expect(launch == .headless)
        #expect(!LaunchStart.showsBrowserWindows(launch))
        #expect(!LaunchStart.waitsForWebApp(launch), "headless sessions must not be terminated by the 60s web-app timer")
        #expect(!LaunchStart.startsOnNewTab(enabled: true, launch: launch))
        #expect(!LaunchMediaGuard(launch: launch).isArmed)
        #expect(!MCPAgentLaunch.activatesAtLaunch(environment: [:], measured: false, autoUpdate: false, headless: true))
        #expect(MCPAgentLaunch.activatesAtLaunch(environment: [:], measured: false, autoUpdate: false, headless: false))
        let webApp = LaunchStart.launch(firstRun: false, automaticUpdate: false, withLinks: false, byWebApp: true, headless: false)
        #expect(webApp == .forWebApp)
        #expect(LaunchStart.waitsForWebApp(webApp))
        #expect(!LaunchStart.showsBrowserWindows(webApp))
        let normal = LaunchStart.launch(firstRun: false, automaticUpdate: false, withLinks: false, byWebApp: false, headless: false)
        #expect(normal == .opened)
        #expect(LaunchStart.showsBrowserWindows(normal))
        #expect(!LaunchStart.waitsForWebApp(normal))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2658"))
    func headlessNeverRunsOnTheUsersOwnLogins() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("headless-refusal-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let everyday = root.appendingPathComponent("Support/Cra")
        let own = root.appendingPathComponent("own")
        try fm.createDirectory(at: everyday.appendingPathComponent("Chromium"), withIntermediateDirectories: true)
        try fm.createDirectory(at: own, withIntermediateDirectories: true)
        func refusal(_ folder: URL, chromium: URL? = nil, headless: Bool = true) -> HeadlessLaunch.Refusal? {
            HeadlessLaunch.refusal(headless: headless, dataFolder: folder,
                                   chromiumFolder: chromium ?? folder.appendingPathComponent("Chromium"),
                                   defaultFolder: everyday, keychainMarker: "marker")
        }
        #expect(refusal(own) == nil)
        #expect(refusal(root.appendingPathComponent("not made yet")) == nil)
        #expect(refusal(everyday) == .everydayFolder)
        #expect(refusal(everyday, headless: false) == nil, "a Cra with windows runs there as always")
        #expect(refusal(everyday.appendingPathComponent("../Cra/")) == .everydayFolder)
        #expect(refusal(everyday.appendingPathComponent("Chromium")) == .everydayFolder)

        let link = root.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: everyday)
        #expect(refusal(link) == .everydayFolder)
        // A folder of its own around the everyday Chromium folder.
        let around = root.appendingPathComponent("around")
        try fm.createDirectory(at: around, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: around.appendingPathComponent("Chromium"), withDestinationURL: everyday.appendingPathComponent("Chromium"))
        #expect(refusal(around) == .everydayFolder)

        // Another spelling of the same folder, on a Mac's usual case-insensitive disk.
        let shouted = root.appendingPathComponent("SUPPORT/CRA")
        if fm.fileExists(atPath: shouted.path) { #expect(refusal(shouted) == .everydayFolder) }

        // A copy of the everyday folder: Cra's Keychain key opens its cookies wherever it lies.
        let copy = root.appendingPathComponent("copy")
        try fm.createDirectory(at: copy.appendingPathComponent("Chromium"), withIntermediateDirectories: true)
        #expect(refusal(copy) == nil)
        try Data().write(to: copy.appendingPathComponent("Chromium/marker"))
        #expect(refusal(copy) == .keychainProfile)
        #expect(refusal(copy, headless: false) == nil)

        // --user-data-dir names Chromium's folder apart from Cra's own (CRA_DATA_DIR): the logins are where Chromium looks.
        let everydayChromium = everyday.appendingPathComponent("Chromium")
        #expect(refusal(own, chromium: everydayChromium) == .everydayFolder)
        #expect(refusal(own, chromium: everyday) == .everydayFolder)
        #expect(refusal(own, chromium: around.appendingPathComponent("Chromium")) == .everydayFolder)
        #expect(refusal(own, chromium: copy.appendingPathComponent("Chromium")) == .keychainProfile)
        #expect(refusal(everyday, chromium: root.appendingPathComponent("tool")) == .everydayFolder, "Cra's own files are the user's")
        #expect(refusal(own, chromium: root.appendingPathComponent("tool")) == nil)
        #expect(refusal(own, chromium: everydayChromium, headless: false) == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2658"))
    func tabActivationNeverRaisesWindowOrAppInHeadless() {
        for byPage in [false, true] {
            for appActive in [false, true] {
                for windowIsKey in [false, true] {
                    for otherKey in [false, true] {
                        #expect(TabActivationRaise.outcome(byPage: byPage, appActive: appActive,
                                                           windowIsKey: windowIsKey, anotherBrowserWindowIsKey: otherKey,
                                                           headless: true) == .none)
                    }
                }
            }
        }
        #expect(TabActivationRaise.outcome(byPage: true, appActive: false, windowIsKey: false,
                                           anotherBrowserWindowIsKey: false, headless: false) == .windowAndApp)
        #expect(TabActivationRaise.outcome(byPage: false, appActive: true, windowIsKey: false,
                                           anotherBrowserWindowIsKey: false, headless: false) == .window)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2658"))
    func replacedAtLaunchReopensDirectlyInHeadless() {
        #expect(HeadlessLaunch.reopensDirectlyAfterReplace(headless: true, hasCustomDataDir: false))
        #expect(HeadlessLaunch.reopensDirectlyAfterReplace(headless: true, hasCustomDataDir: true))
        #expect(HeadlessLaunch.reopensDirectlyAfterReplace(headless: false, hasCustomDataDir: true))
        #expect(!HeadlessLaunch.reopensDirectlyAfterReplace(headless: false, hasCustomDataDir: false))
    }
}

import Foundation

/// Standard Chromium automation flags (`--headless`, `--headless=*`, `--no-first-run`, `--user-data-dir=<dir>`)
/// passed by Playwright, Puppeteer, Selenium, or direct CDP launchers. Keeping these decisions in CraCore lets
/// `main.swift` and `AppDelegate` keep headless sessions out of the Dock, skip first-launch onboarding and browser
/// windows, avoid stealing focus or hanging on modals, and isolate external `--user-data-dir` profiles from the
/// user's daily data folder.
public enum HeadlessLaunch {
    public static let headlessSwitch = "--headless"
    public static let noFirstRunSwitch = "--no-first-run"

    /// The process activation policy set before AppKit finishes launching.
    public enum ActivationPolicy: Equatable, Sendable {
        case regular
        case accessory
        case prohibited
    }

    /// What `main.swift` does when Chromium exits without becoming ready.
    public enum StartupFailureAction: Equatable, Sendable {
        case activateOtherInstanceAndExit
        case showModalAndExit
        case exitQuietly(code: Int32)
    }

    /// Command-line flags before `--` (end of options), skipping `argv[0]`.
    private static func switchArguments(from arguments: [String]) -> ArraySlice<String> {
        let rest = arguments.dropFirst()
        guard let end = rest.firstIndex(of: "--") else { return rest }
        return rest[..<end]
    }

    /// Whether Chromium's headless switch (`--headless`, `--headless=new`, `--headless=old`, `--headless=chrome`) was passed.
    public static func isHeadless(arguments: [String]) -> Bool {
        switchArguments(from: arguments).contains { arg in
            if arg == headlessSwitch { return true }
            guard arg.hasPrefix(headlessSwitch + "=") else { return false }
            let value = arg.dropFirst(headlessSwitch.count + 1).lowercased()
            return value != "0" && value != "false"
        }
    }

    /// Whether first-run onboarding should be skipped (`--no-first-run` or any headless switch).
    public static func skipsFirstRun(arguments: [String]) -> Bool {
        isHeadless(arguments: arguments) || switchArguments(from: arguments).contains(noFirstRunSwitch)
    }

    /// Whether this launch should run first-run onboarding (the welcome intro and import flow).
    public static func needsOnboarding(hasSeenImportPrompt: Bool, tabCount: Int, arguments: [String]) -> Bool {
        !skipsFirstRun(arguments: arguments) && !hasSeenImportPrompt && tabCount <= 2
    }

    /// Activation policy before AppKit finishes launching: headless runs `.prohibited` (no Dock icon, cannot be
    /// activated), web-app launcher runs `.accessory`, and normal launches run `.regular`.
    public static func activationPolicyAtLaunch(headless: Bool, startedByAppLauncher: Bool) -> ActivationPolicy {
        if headless { return .prohibited }
        return MenuBarMode.showsInDockAtLaunch(startedByAppLauncher: startedByAppLauncher) ? .regular : .accessory
    }

    /// Whether Cra starts interactive desktop integrations (menu bar item, Dock tile, updater, global key monitors,
    /// foreground watchers, usage sharing).
    public static func enablesDesktopServices(headless: Bool) -> Bool {
        !headless
    }

    /// Whether `ExtensionStartUpPages` drops new tabs in the first 10 s after launch. Headless CDP clients
    /// call `Target.createTarget` immediately after launch, and returning nil from the tab handler makes the
    /// engine close the page.
    public static func dropsExtensionStartUpPages(headless: Bool) -> Bool {
        !headless
    }

    /// Whether quit may stay in the menu bar or present a confirmation dialog. Headless launches always quit
    /// immediately so CDP `Browser.close` never blocks on "Warn before quitting" or stays resident.
    public static func promptsOrStaysOnQuit(headless: Bool) -> Bool {
        !headless
    }

    /// Whether startup failure activates an existing Cra instance, shows a modal dialog, or exits quietly to stderr.
    public static func startupFailureAction(headless: Bool, anotherInstanceWasNotified: Bool) -> StartupFailureAction {
        if headless {
            return .exitQuietly(code: anotherInstanceWasNotified ? 0 : 1)
        }
        return anotherInstanceWasNotified ? .activateOtherInstanceAndExit : .showModalAndExit
    }

    /// Whether `ReplacedAtLaunch` re-execs the Cra binary directly with its command-line arguments instead of
    /// relaunching the bundle through `/usr/bin/open` (which would drop `--headless` flags).
    public static func reopensDirectlyAfterReplace(headless: Bool, hasCustomDataDir: Bool) -> Bool {
        headless || hasCustomDataDir
    }

    /// The Chromium user-data-dir from an explicit `--user-data-dir=<dir>` switch (before `--`, last switch wins),
    /// standardized to an absolute path so Playwright/Puppeteer seed `<dir>/Default` and read `<dir>/DevToolsActivePort`
    /// directly in `<dir>` rather than `<dir>/Chromium`. Returns `nil` when no non-empty switch was passed.
    public static func chromiumUserDataDir(arguments: [String]) -> String? {
        DataFolderPath.chromiumUserDataDir(arguments: arguments)
    }

    /// Isolates Cra's own data folder (`CRA_DATA_DIR`) when an external `--user-data-dir=<dir>` is passed without
    /// `CRA_DATA_DIR`:
    /// - For `<folder>/Chromium` (a Cra data folder's Chromium directory, e.g. from Chrome's app shim), returns
    ///   `<folder>`, or `nil` when `<folder>` resolves to `defaultFolder`.
    /// - For any other `<dir>`, returns `<dir>/.cra` so Cra's own files (`sidebar.json`, `settings.json`, logs,
    ///   caches) stay isolated from both the user's daily profile and Chromium's own files in `<dir>`.
    public static func dataFolder(arguments: [String], environment: [String: String], defaultFolder: String) -> String? {
        if let own = environment["CRA_DATA_DIR"], !own.isEmpty { return nil }
        guard let raw = chromiumUserDataDir(arguments: arguments) else { return nil }
        let url = URL(fileURLWithPath: raw, isDirectory: true).standardizedFileURL
        let parent = url.deletingLastPathComponent()
        if url.lastPathComponent == "Chromium", parent.path != "/" {
            let resolved = { (u: URL) in u.resolvingSymlinksInPath().path }
            let defaultURL = URL(fileURLWithPath: defaultFolder, isDirectory: true).standardizedFileURL
            return resolved(parent) == resolved(defaultURL) ? nil : parent.path
        }
        return url.appendingPathComponent(".cra", isDirectory: true).path
    }
}

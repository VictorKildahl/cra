import AppKit
import Observation
import ServiceManagement

/// Default browser, Dock tile and login item: what Dia's onboarding step
/// (NewDefaultBrowserController: DefaultBrowserClient, DockClient,
/// LaunchAtLoginClient) and Arc's "Set as Default Browser" menu item change.
/// See docs/arc-reverse-engineering.md, "Default browser".
@MainActor
@Observable
final class SystemIntegration {
    static let shared = SystemIntegration()

    private(set) var isDefaultBrowser = false
    /// The app that opens web links now, when it is not Cra.
    private(set) var defaultBrowserURL: URL?
    private(set) var isInDock = false
    private(set) var launchesAtLogin = false
    /// The system's "change your default web browser" dialog is up.
    private(set) var isPromptingDefault = false

    var defaultBrowserName: String? {
        defaultBrowserURL.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") }
    }

    private init() {
        refresh()
        // The default browser and login items can change in System Settings while Cra runs.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshOffMainThread() }
        }
    }

    /// How often each look ran since launch, for cra://debug?systemLooks (#1584), and how often the Dock's and the
    /// login item's ran on the main thread (systemLooksOnMain).
    @ObservationIgnored private(set) var looks = (browser: 0, dock: 0, loginItem: 0)
    @ObservationIgnored private(set) var looksOnMain = (dock: 0, loginItem: 0)

    func refresh() {
        refreshDefaultBrowser()
        looks.dock += 1
        looksOnMain.dock += 1
        let docked = Dock.contains(bundleID: Bundle.main.bundleIdentifier ?? "", in: Dock.persistentApps())
        if isInDock != docked { isInDock = docked }
        looks.loginItem += 1
        looksOnMain.loginItem += 1
        let login = SMAppService.mainApp.status == .enabled
        if launchesAtLogin != login { launchesAtLogin = login }
    }

    /// The same looks for Cra coming forward, made off the main thread. The login item's status is a round trip to
    /// macOS's background task service (#1584), and made on every ⌘Tab back it held the main thread as Cra came to
    /// the front, where the windows wait for it (Discord, nyx: Cra took about a second to come forward).
    private func refreshOffMainThread() {
        let id = Bundle.main.bundleIdentifier ?? ""
        Task.detached(priority: .userInitiated) { [weak self] in
            let handler = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!)
            let handlerID = handler.flatMap { Bundle(url: $0)?.bundleIdentifier }
            let docked = Dock.contains(bundleID: id, in: Dock.persistentApps())
            let login = SMAppService.mainApp.status == .enabled
            await self?.took(handler: handler, isCra: handlerID == id, docked: docked, login: login)
        }
    }

    private func took(handler: URL?, isCra: Bool, docked: Bool, login: Bool) {
        looks.browser += 1
        looks.dock += 1
        looks.loginItem += 1
        setDefaultBrowser(handler, isCra: isCra)
        if isInDock != docked { isInDock = docked }
        if launchesAtLogin != login { launchesAtLogin = login }
    }

    /// Only which app opens web links: what the Cra menu's Set as Default Browser row needs each time the menu opens.
    /// The menu ran the whole `refresh`, and the login item's status is a round trip to macOS's background task
    /// service, which can keep the main thread waiting: the Cra menu took about three seconds to open on a 2019
    /// MacBook Pro with macOS 15 (#1584).
    func refreshDefaultBrowser() {
        looks.browser += 1
        let handler = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!)
        setDefaultBrowser(handler, isCra: handler.flatMap { Bundle(url: $0)?.bundleIdentifier } == Bundle.main.bundleIdentifier)
    }

    private func setDefaultBrowser(_ handler: URL?, isCra: Bool) {
        if isDefaultBrowser != isCra { isDefaultBrowser = isCra }
        let other = isCra ? nil : handler
        if defaultBrowserURL != other { defaultBrowserURL = other }
    }

    /// Asks macOS to make Cra the default browser; the system shows its own
    /// confirmation, and declining it leaves the old browser in place.
    @discardableResult
    func makeDefaultBrowser() async -> Bool {
        refresh()
        guard !isDefaultBrowser, !isPromptingDefault else { return isDefaultBrowser }
        isPromptingDefault = true
        defer { isPromptingDefault = false }
        let app = Bundle.main.bundleURL
        do {
            // One confirmation covers http, https and HTML files; https is asked
            // for separately only if LaunchServices left it behind.
            try await NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: "http")
            if NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!)?.standardizedFileURL != app.standardizedFileURL {
                try await NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: "https")
            }
        } catch {
            NSLog("Cra: default browser not changed: \(error.localizedDescription)")
        }
        refresh()
        return isDefaultBrowser
    }

    /// Gives web links back to `app` (the home page's Switch Back, after a week's try); macOS confirms as for Cra.
    @discardableResult
    func makeDefaultBrowser(_ app: URL) async -> Bool {
        do {
            try await NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: "http")
            if NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!)?.standardizedFileURL != app.standardizedFileURL {
                try await NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: "https")
            }
        } catch {
            NSLog("Cra: default browser not given back: \(error.localizedDescription)")
        }
        refresh()
        return !isDefaultBrowser
    }

    /// Puts Cra's tile next to the current default browser's (Dia's DockClient
    /// order: beforeDefaultBrowser / afterDefaultBrowser) and restarts the Dock.
    @discardableResult
    func addToDock() -> Bool {
        guard let id = Bundle.main.bundleIdentifier else { return false }
        let apps = Dock.persistentApps()
        guard !Dock.contains(bundleID: id, in: apps) else { isInDock = true; return true }
        let updated = Dock.inserting(app: Bundle.main.bundleURL, bundleID: id, into: apps,
                                     after: defaultBrowserURL.flatMap { Bundle(url: $0)?.bundleIdentifier })
        guard Dock.write(updated) else { return false }
        isInDock = true
        return true
    }

    /// Returns an error message when macOS refused the change.
    @discardableResult
    func setLaunchAtLogin(_ on: Bool) -> String? {
        defer { refresh() }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            if on && SMAppService.mainApp.status == .requiresApproval {
                return "Allow Cra in System Settings ▸ General ▸ Login Items."
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}

/// The Dock's `persistent-apps` list (com.apple.dock), read and written the way
/// `defaults` does; the Dock only picks a change up when it restarts.
enum Dock {
    static let domain = "com.apple.dock" as CFString
    static let key = "persistent-apps" as CFString

    static func persistentApps() -> [[String: Any]] {
        CFPreferencesCopyAppValue(key, domain) as? [[String: Any]] ?? []
    }

    static func bundleID(of tile: [String: Any]) -> String? {
        (tile["tile-data"] as? [String: Any])?["bundle-identifier"] as? String
    }

    static func contains(bundleID id: String, in apps: [[String: Any]]) -> Bool {
        !id.isEmpty && apps.contains { bundleID(of: $0) == id }
    }

    /// The list with a tile for `app` after the tile of `neighbour`, or at the end.
    static func inserting(app: URL, bundleID id: String, into apps: [[String: Any]], after neighbour: String?) -> [[String: Any]] {
        let tile: [String: Any] = [
            "tile-type": "file-tile",
            "tile-data": [
                "bundle-identifier": id,
                "file-label": FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: ""),
                "file-type": 41,
                "file-data": ["_CFURLString": app.absoluteString, "_CFURLStringType": 15] as [String: Any],
            ] as [String: Any],
        ]
        var out = apps
        let index = neighbour.flatMap { n in apps.firstIndex { bundleID(of: $0) == n } }.map { $0 + 1 } ?? apps.count
        out.insert(tile, at: index)
        return out
    }

    static func write(_ apps: [[String: Any]]) -> Bool {
        CFPreferencesSetAppValue(key, apps as CFArray, domain)
        guard CFPreferencesAppSynchronize(domain) else { return false }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        p.arguments = ["Dock"]
        do { try p.run() } catch { return false }
        return true
    }
}

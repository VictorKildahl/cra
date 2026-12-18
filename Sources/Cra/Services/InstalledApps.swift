import CraEngine
import Foundation
import Observation

/// The sites installed as apps (Discussion #470), in every profile that has loaded, for Settings ▸ Links ▸ Apps…, and
/// where a link clicked in one of them goes.
@MainActor @Observable
final class InstalledApps {
    static let shared = InstalledApps()

    struct App: Identifiable, Equatable {
        var app: InstalledWebApp
        /// The engine's profile path (nil: Default).
        var profilePath: String?
        var id: String { (profilePath ?? "Default") + "/" + app.id }
    }

    private(set) var apps: [App] = []

    /// Reads the list again from every loaded profile (Default and `store`'s).
    func reload(store: SidebarStore? = nil) {
        let folders = ["Default"] + ((store ?? Self.store?())?.profiles.map(\.directoryName) ?? [])
        var found: [App] = []
        for folder in Set(folders) {
            let path = ExtensionStore.profilePath(folder)
            for row in CraEngineRuntime.installedApps(forProfile: path) {
                guard let id = row["id"] as? String, let name = row["name"] as? String,
                      let start = row["startURL"] as? String, let scope = row["scope"] as? String else { continue }
                found.append(App(app: InstalledWebApp(id: id, name: name, startURL: start, scope: scope, profile: folder),
                                 profilePath: path))
            }
        }
        let order = InstalledWebApp.sorted(found.map(\.app)).map(\.id)
        apps = found.sorted { (order.firstIndex(of: $0.app.id) ?? 0) < (order.firstIndex(of: $1.app.id) ?? 0) }
        CraLog.note("installed apps: \(apps.map { "\($0.app.name) (\($0.app.profile), launcher \(Self.launcher(named: $0.app.name).map { _ in "in Cra Apps" } ?? "missing"))" }.joined(separator: ", "))")
    }

    /// The app's launcher, which the engine writes to ~/Applications/Cra Apps (app_mode_loader in an app of the
    /// app's name), or nil when it isn't there.
    static func launcher(named name: String) -> URL? {
        guard let apps = FileManager.default.urls(for: .applicationDirectory, in: .userDomainMask).first else { return nil }
        let url = apps.appendingPathComponent("Cra Apps.localized", isDirectory: true).appendingPathComponent(name + ".app", isDirectory: true)
        return FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/MacOS/app_mode_loader").path) ? url : nil
    }

    func open(_ app: App) {
        let opened = CraEngineRuntime.launchApp(app.app.id, profilePath: app.profilePath)
        CraLog.note("installed apps: \(opened ? "opened" : "couldn't open") \(app.app.name)")
    }

    func remove(_ app: App) {
        CraEngineRuntime.uninstallApp(app.app.id, profilePath: app.profilePath) { [weak self] removed in
            MainActor.assumeIsolated {
                CraLog.note("installed apps: \(removed ? "removed" : "couldn't remove") \(app.app.name)")
                self?.reload()
            }
        }
    }

    /// The store the app runs on, for reloads that don't pass one.
    static var store: (() -> SidebarStore?)?

    /// A link clicked in an app's window to another place than the app's own pages: by the setting (WebAppLinks), it
    /// stays, or leaves the app the way a link from any other app reaches Cra, through Air Traffic Control.
    static func installLinkHandler(settings: @escaping () -> AppSettings, open: @escaping (String) -> Void) {
        CraEngineRuntime.setInstalledAppLinkHandler { url, scope, _ in
            MainActor.assumeIsolated {
                let destination = WebAppLinks.destination(for: url, scope: scope, policy: settings().appLinks, newTab: false)
                CraLog.note("app link: \(url) from an app scoped \(scope) → \(destination == .cra ? "Cra" : "the app")")
                guard destination == .cra else { return false }
                open(url)
                return true
            }
        }
    }
}

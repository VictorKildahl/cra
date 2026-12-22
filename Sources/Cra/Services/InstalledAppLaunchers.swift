import AppKit

/// The installed sites' apps (Discussion #470) that are open: their launchers in Applications ▸ Cra Apps, Chrome's app
/// shims, each a running app of its own while its app has a window (the window lives in the launcher's process; the
/// launcher ends when Chrome lets go of the app as its last window closes, AppShimManager::OnAppDeactivated). Cra
/// stays for them when it is quit and quits after the last one (#2334). A launcher Chrome runs in the background to post
/// a notification isn't an open app (WebAppLaunch.isOpenApp); it becomes one when the app is opened, so its activation
/// policy is watched.
@MainActor
final class InstalledAppLaunchers {
    static let shared = InstalledAppLaunchers()

    /// Called on each change with how many apps are open.
    var changed: ((Int) -> Void)?
    private(set) var count = 0
    private var running: [pid_t: (app: NSRunningApplication, policy: NSKeyValueObservation)] = [:]
    private var observers: [NSObjectProtocol] = []

    private var craBundleID: String { Bundle.main.bundleIdentifier ?? "" }

    func start() {
        guard observers.isEmpty else { return }
        for app in NSWorkspace.shared.runningApplications { add(app) }
        count = openApps
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated {
                    guard let self, let app else { return }
                    // One that ended is let go by its process, whatever its bundle says now (an app removed while open).
                    if name == NSWorkspace.didLaunchApplicationNotification { self.add(app) } else { self.drop(app.processIdentifier) }
                    self.recount()
                }
            })
        }
        CraLog.note("app launchers: \(count) running at start")
    }

    private var openApps: Int {
        running.values.filter { !$0.app.isTerminated && WebAppLaunch.isOpenApp(hasDockIcon: $0.app.activationPolicy == .regular) }.count
    }

    private func add(_ app: NSRunningApplication) {
        guard running[app.processIdentifier] == nil, isLauncher(app) else { return }
        running[app.processIdentifier] = (app, app.observe(\.activationPolicy) { [weak self] _, _ in
            DispatchQueue.main.async { self?.recount() }
        })
        if app.activationPolicy != .regular { CraLog.note("app launchers: \(app.bundleIdentifier ?? "?") runs in the background, no app open") }
    }

    /// The watching ends before the app is let go: an NSRunningApplication freed with its observation still on crashes Cra
    /// in AppKit's removeObserver:.
    private func drop(_ pid: pid_t) {
        running[pid]?.policy.invalidate()
        running[pid] = nil
    }

    /// Of this Cra's data folder: its Info.plist names the app's folder in the data folder it belongs to, read only in
    /// an Applications folder (WebAppLaunch.readsInfo).
    private func isLauncher(_ app: NSRunningApplication) -> Bool {
        guard WebAppLaunch.isAppLauncher(bundleID: app.bundleIdentifier, craBundleID: craBundleID) else { return false }
        let readable = app.bundleURL.flatMap { WebAppLaunch.readsInfo(ofLauncherAt: $0.path) ? $0 : nil }
        let folder = readable.flatMap { Bundle(url: $0) }?.object(forInfoDictionaryKey: "CrAppModeUserDataDir") as? String
        return WebAppLaunch.isAppLauncher(bundleID: app.bundleIdentifier, craBundleID: craBundleID, launcherAppFolder: folder,
                                          chromiumFolder: AppPaths.chromiumCache.path)
    }

    private func recount() {
        let now = openApps
        guard now != count else { return }
        CraLog.note("app launchers: an app \(now > count ? "opened" : "closed"), \(now) running")
        count = now
        changed?(now)
    }
}

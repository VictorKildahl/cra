import Foundation
import Observation
import UserNotifications

/// Whether macOS lets Cra post notifications, as Notify Me's UI says it.
enum PageWatchNotificationPermission: Equatable {
    /// Not asked yet: the first watch asks.
    case notAsked
    case allowed
    /// Off in System Settings ▸ Notifications: matches still show in Cra (the unread dot, a toast, the history).
    case denied
}

/// The system's notification center as Notify Me uses it, so the harness never reaches the real one (which needs an
/// app bundle and would put up the permission prompt).
@MainActor
protocol PageWatchNotificationCenter: AnyObject {
    func permission() async -> PageWatchNotificationPermission
    /// Puts up the system's prompt when it hasn't been answered; the answer.
    func requestPermission() async -> PageWatchNotificationPermission
    func post(identifier: String, title: String, body: String, userInfo: [String: String])
}

/// Max ▸ Notify Me's notices of a match. Cra's main process posts these itself (page notifications come from
/// Chromium's Alerts helper and its own permission): the page's name as the title, what changed as the body
/// (`PageWatchNotification`). Clicking one opens the page. In Cra the page's sidebar row gets the unread dot and, with
/// Cra in front, a toast says it instead of a banner (`inApp`).
@MainActor @Observable
final class PageWatchNotifier {
    /// Keys of a notification's userInfo: what a click opens.
    static let urlKey = "pageWatchURL"
    static let profileKey = "pageWatchProfile"
    static let watchKey = "pageWatchID"

    private(set) var permission: PageWatchNotificationPermission = .notAsked
    /// The matches delivered since launch and the last one's text. A scenario can't see a system notification, and a
    /// toast shows only while Cra is in front, so `cra://debug?pageWatch=state` reads what was put to the person here.
    private(set) var deliveredCount = 0
    private(set) var lastDelivered: PageWatchNotification.Content?
    /// The same for notices of a watch that keeps failing.
    private(set) var brokenCount = 0
    private(set) var lastBroken: PageWatchNotification.Content?

    @ObservationIgnored private let center: PageWatchNotificationCenter?
    @ObservationIgnored private let inApp: @MainActor (PageWatch, PageWatchNotification.Content) -> Void
    @ObservationIgnored private var asking = false

    /// - Parameters:
    ///   - center: nil where there is none (no app bundle): matches then show in Cra alone.
    ///   - inApp: the unread dot on the page's row, and the toast while Cra is in front.
    init(center: PageWatchNotificationCenter?, inApp: @escaping @MainActor (PageWatch, PageWatchNotification.Content) -> Void) {
        self.center = center
        self.inApp = inApp
    }

    /// Reads the permission again: at launch, and when Cra comes to the front (the person may have changed it in
    /// System Settings).
    func refreshPermission() {
        guard let center else { return }
        Task { @MainActor [weak self] in
            let now = await center.permission()
            if self?.permission != now { self?.permission = now }
        }
    }

    /// Asks once, when a watch is added: not at launch, where nobody has asked Cra for anything yet.
    func requestPermissionIfNeeded() {
        guard let center, !asking else { return }
        asking = true
        Task { @MainActor [weak self] in
            var now = await center.permission()
            if now == .notAsked {
                now = await center.requestPermission()
                CraLog.note("Notify Me: notifications \(now == .allowed ? "allowed" : "not allowed")")
            }
            self?.asking = false
            if self?.permission != now { self?.permission = now }
        }
    }

    /// `watch` matched: Cra shows it, and the system too unless notifications are off.
    func deliver(_ watch: PageWatch, answer: PageWatchAnswer) {
        let content = PageWatchNotification.content(for: watch, answer: answer)
        deliveredCount += 1
        lastDelivered = content
        inApp(watch, content)
        guard let center else { return }
        var info = [Self.urlKey: watch.url, Self.watchKey: watch.id.uuidString]
        if let profile = watch.profileID { info[Self.profileKey] = profile.uuidString }
        // One identifier per match: an older notification about the page stays in Notification Center.
        center.post(identifier: "page-watch-\(watch.id.uuidString)-\(UUID().uuidString)", title: content.title,
                    body: content.body, userInfo: info)
    }

    /// `watch` keeps failing (`PageWatchNotification.broken`): said the way a match is, so the page's row gets its dot
    /// and a click opens the page, where the person can sign in again or see what became of it.
    func tellBroken(_ watch: PageWatch, content: PageWatchNotification.Content) {
        brokenCount += 1
        lastBroken = content
        inApp(watch, content)
        guard let center else { return }
        var info = [Self.urlKey: watch.url, Self.watchKey: watch.id.uuidString]
        if let profile = watch.profileID { info[Self.profileKey] = profile.uuidString }
        // One per watch: a second run of failures replaces the first notice instead of stacking under it.
        center.post(identifier: "page-watch-broken-\(watch.id.uuidString)", title: content.title, body: content.body, userInfo: info)
    }

    /// The page a clicked notification opens: its address and profile, or nil for one that isn't Notify Me's.
    static func target(of userInfo: [String: String]) -> (url: String, profileID: UUID?)? {
        guard let url = userInfo[urlKey], PageWatchPolicy.canWatch(url: url, incognito: false) else { return nil }
        return (url, userInfo[profileKey].flatMap(UUID.init(uuidString:)))
    }
}

/// `UNUserNotificationCenter` for the app. It is also the center's delegate, which must be in place before launch
/// ends so a click that started Cra still arrives (`opened`).
@MainActor
final class SystemPageWatchNotificationCenter: NSObject, PageWatchNotificationCenter, UNUserNotificationCenterDelegate {
    /// A click on a notification of Notify Me's, with its userInfo.
    var opened: ([String: String]) -> Void = { _ in }
    /// Cra is in front: the toast has said it, so the notification goes to Notification Center without a banner.
    var appIsActive: () -> Bool = { false }

    private let center: UNUserNotificationCenter

    /// Nil without an app bundle: UNUserNotificationCenter raises there.
    static func make() -> SystemPageWatchNotificationCenter? {
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundleURL.pathExtension == "app" else { return nil }
        return SystemPageWatchNotificationCenter(center: .current())
    }

    private init(center: UNUserNotificationCenter) {
        self.center = center
        super.init()
        // Nothing else in Cra's process sets one (Chromium posts page notifications from its Alerts helper); if that
        // changes, the log says so, since only one delegate gets the clicks.
        if center.delegate != nil { CraLog.note("Notify Me: replaced another notification delegate") }
        center.delegate = self
    }

    func permission() async -> PageWatchNotificationPermission {
        Self.permission(await center.notificationSettings().authorizationStatus)
    }

    func requestPermission() async -> PageWatchNotificationPermission {
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
        return await permission()
    }

    func post(identifier: String, title: String, body: String, userInfo: [String: String]) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = userInfo
        content.threadIdentifier = userInfo[PageWatchNotifier.watchKey] ?? "page-watch"
        center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil)) { error in
            if error != nil { CraLog.note("Notify Me: the notification wasn't posted") }
        }
    }

    private static func permission(_ status: UNAuthorizationStatus) -> PageWatchNotificationPermission {
        switch status {
        case .notDetermined: .notAsked
        case .denied: .denied
        default: .allowed
        }
    }

    // The center calls its delegate on a queue of its own.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        DispatchQueue.main.async {
            let active = MainActor.assumeIsolated { self.appIsActive() }
            completionHandler(active ? [.list] : [.banner, .list, .sound])
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo as? [String: String] ?? [:]
        let clicked = response.actionIdentifier == UNNotificationDefaultActionIdentifier
        DispatchQueue.main.async {
            if clicked { MainActor.assumeIsolated { self.opened(info) } }
            completionHandler()
        }
    }
}

import Foundation
import ObjectiveC
@preconcurrency import UserNotifications

// UNUserNotificationCenter is the one notification center in Cra's process, for Notify Me and for Chromium's page
// banners alike. macOS keeps an app on one kind of notification client, and it remembers which: once 0.1.65–0.1.67 had
// used UNUserNotificationCenter (Notify Me), usernoted recorded dk.kildahl.cra as a modern client for good. It refused
// every NSUserNotificationCenter banner Chromium posted ("Legacy client dk.kildahl.cra connecting to modern client.
// You can't mix modern clients with legacy clients"), and still does after Cra quits and after usernoted restarts, so
// 0.1.68's move of Notify Me to the old center didn't bring them back (GitHub #1310). Chromium's in-process banners
// now go through UNUserNotificationCenter too (engine: cra-notifications-modern-client.patch, turned on by
// ChromiumStartFeatures.modernNotifications), and nothing in Cra's process uses NSUserNotificationCenter
// (scripts/lint.py `legacy-notifications-in-app`). A modern client is taken on a Mac that had only seen the legacy one.

/// Notify Me's notices, on Cra's UNUserNotificationCenter beside Chromium's page banners.
@MainActor
final class SystemPageWatchNotificationCenter: PageWatchNotificationCenter {
    /// A click on a notification of Notify Me's, with its userInfo.
    var opened: ([String: String]) -> Void = { _ in }
    /// Cra is in front: the toast has said it, so the notification goes to Notification Center without a banner.
    var appIsActive: () -> Bool = { false }

    private let center: UNUserNotificationCenter
    private let relay: NotificationCenterRelay

    /// Nil without an app bundle: UNUserNotificationCenter raises there.
    static func make() -> SystemPageWatchNotificationCenter? {
        guard ChromiumStartFeatures.notificationCenterUsable(bundleIdentifier: Bundle.main.bundleIdentifier,
                                                             bundlePath: Bundle.main.bundlePath) else { return nil }
        return SystemPageWatchNotificationCenter(center: .current())
    }

    /// At launch, before it ends, so a click that started Cra reaches `opened`.
    private init(center: UNUserNotificationCenter) {
        self.center = center
        relay = NotificationCenterRelay.install(on: center)
        relay.own = { [weak self] info in self?.opened(info) }
        relay.ownBanner = { [weak self] in !(self?.appIsActive() ?? false) }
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
        // The same identifier replaces the notice it names (a watch's broken notice).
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

    /// What `cra://debug?notifications=` reads: the delegate, macOS's permission and the page notifications macOS
    /// holds in Notification Center (the ones it took).
    func debugState() async -> String {
        let status = await center.notificationSettings().authorizationStatus
        let delivered = await center.deliveredNotifications()
        let pages = delivered.filter { !NotificationCenterRelay.isOwn($0.request.content.userInfo) }.count
        let permission = switch status {
        case .notDetermined: "not asked"
        case .denied: "denied"
        default: "allowed"
        }
        return "relay \(center.delegate === relay ? "is" : "is not") the center's delegate, \(relay.debugState), "
            + "macOS permission \(permission), page notifications in Notification Center \(pages)"
    }
}

/// The delegate of Cra's UNUserNotificationCenter for as long as Cra runs. The center has one delegate, and Chromium
/// sets its own when its banner service starts (MacNotificationServiceUN) and clears it when the service goes. Its
/// setter is replaced on the center's class, so whatever is set becomes the relay's `chromium` and the relay stays the
/// delegate: Notify Me's notifications (userInfo with `PageWatchNotifier.urlKey`) are answered here, everything else
/// goes to Chromium's delegate as if it were the center's. Chromium never sees Notify Me's: it would read their missing
/// metadata as a notification of no profile and drop the click.
final class NotificationCenterRelay: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    /// A click on one of Notify Me's, on the main thread.
    var own: @MainActor ([String: String]) -> Void = { _ in }
    /// Whether one of Notify Me's shows as a banner, asked on the main thread.
    var ownBanner: @MainActor () -> Bool = { true }

    private let lock = NSLock()
    private weak var chromiumDelegate: NSObject?
    private var pagesPresented = 0

    /// The delegate Chromium last set, nil while its service is stopped.
    var chromium: NSObject? {
        get { lock.withLock { chromiumDelegate } }
        set { lock.withLock { chromiumDelegate = newValue } }
    }

    /// One relay per center class: the replaced setter holds it.
    private static var relays: [ObjectIdentifier: NotificationCenterRelay] = [:]
    private static let relaysLock = NSLock()

    /// Makes the relay `center`'s delegate for good, taking the delegate already set as Chromium's. Calling it again
    /// for the same center gives the same relay.
    static func install(on center: UNUserNotificationCenter) -> NotificationCenterRelay {
        guard let cls = object_getClass(center) else { return NotificationCenterRelay() }
        let key = ObjectIdentifier(cls)
        if let relay = relaysLock.withLock({ relays[key] }) { return relay }
        let relay = NotificationCenterRelay()
        relaysLock.withLock { relays[key] = relay }
        let selector = #selector(setter: UNUserNotificationCenter.delegate)
        guard let method = class_getInstanceMethod(cls, selector) else { return relay }
        typealias Setter = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Setter.self)
        let replacement: @convention(block) (AnyObject, AnyObject?) -> Void = { center, delegate in
            if delegate !== relay { relay.chromium = delegate as? NSObject }
            original(center, selector, relay)
        }
        let imp = imp_implementationWithBlock(replacement)
        // On the center's own class: an inherited setter is overridden there, not changed for every subclass.
        if !class_addMethod(cls, selector, imp, method_getTypeEncoding(method)) { method_setImplementation(method, imp) }
        let before = center.delegate as? NSObject
        center.delegate = relay
        if let before, before !== relay { relay.chromium = before }
        return relay
    }

    static func isOwn(_ userInfo: [AnyHashable: Any]) -> Bool { userInfo[PageWatchNotifier.urlKey] != nil }

    var debugState: String {
        let (chromium, presented) = lock.withLock { (chromiumDelegate, pagesPresented) }
        return "Chromium's delegate \(chromium == nil ? "none" : "relayed"), page banners presented \(presented)"
    }

    private var chromiumDelegateForCalls: UNUserNotificationCenterDelegate? { chromium as? UNUserNotificationCenterDelegate }

    // The center calls its delegate on a queue of its own.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        if Self.isOwn(notification.request.content.userInfo) {
            DispatchQueue.main.async {
                let banner = MainActor.assumeIsolated { self.ownBanner() }
                completionHandler(banner ? [.banner, .list, .sound] : [.list])
            }
            return
        }
        // macOS took a page's notification with Cra in front: the first since launch goes in cra.log.
        let first = lock.withLock { pagesPresented += 1; return pagesPresented == 1 }
        if first { CraLog.note("Notifications: macOS took a page's notification") }
        // Chromium's answer, or a banner without it.
        if let chromium = chromiumDelegateForCalls,
           chromium.responds(to: #selector(UNUserNotificationCenterDelegate.userNotificationCenter(_:willPresent:withCompletionHandler:))) {
            chromium.userNotificationCenter?(center, willPresent: notification, withCompletionHandler: completionHandler)
        } else {
            completionHandler([.banner, .list, .sound])
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let userInfo = response.notification.request.content.userInfo
        if Self.isOwn(userInfo) {
            let info = userInfo as? [String: String] ?? [:]
            // Only the notification itself opens the page.
            let clicked = response.actionIdentifier == UNNotificationDefaultActionIdentifier
            DispatchQueue.main.async {
                if clicked { MainActor.assumeIsolated { self.own(info) } }
                completionHandler()
            }
            return
        }
        if let chromium = chromiumDelegateForCalls,
           chromium.responds(to: #selector(UNUserNotificationCenterDelegate.userNotificationCenter(_:didReceive:withCompletionHandler:))) {
            chromium.userNotificationCenter?(center, didReceive: response, withCompletionHandler: completionHandler)
        } else {
            completionHandler()
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, openSettingsFor notification: UNNotification?) {
        chromiumDelegateForCalls?.userNotificationCenter?(center, openSettingsFor: notification)
    }
}

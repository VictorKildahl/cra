import Foundation
import ObjectiveC

// Foundation's NSUserNotificationCenter, deprecated since macOS 11, is on purpose: it is the center Chromium posts every
// page banner through from Cra's own process (chrome/services/mac_notifications: MacNotificationServiceNS, bound in
// process for banners; only `requireInteraction` alerts and progress come from the Alerts helper, under its own bundle
// id). macOS serves an app one kind of client. Once Cra's process had used UNUserNotificationCenter (Notify Me, 0.1.65),
// usernoted answered Chromium's banners with "Legacy client dk.kildahl.cra connecting to modern client. You can't mix
// modern clients with legacy clients" and dropped them: no page could notify, Slack's and a test page's alike (GitHub
// #1310, 0.1.65 to 0.1.67). So nothing in Cra's process touches UserNotifications (scripts/lint.py
// `user-notifications-in-app`), and Notify Me posts where Chromium does.

/// Notify Me's notices, on Cra's NSUserNotificationCenter beside Chromium's page banners.
///
/// That center has no permission to ask for: macOS shows an app's notifications until the person turns them off in
/// System Settings ▸ Notifications, and the old API can't read that switch, so `permission()` says allowed. A match
/// still shows in Cra either way (the unread dot, a toast, the history).
@MainActor
final class SystemPageWatchNotificationCenter: PageWatchNotificationCenter {
    /// A click on a notification of Notify Me's, with its userInfo.
    var opened: ([String: String]) -> Void = { _ in }
    /// Cra is in front: the toast has said it, so the notification goes to Notification Center without a banner.
    var appIsActive: () -> Bool = { false }

    private let center: NSUserNotificationCenter
    private let relay: NotificationCenterRelay

    /// Nil without an app bundle: there is no center for a bare executable.
    static func make() -> SystemPageWatchNotificationCenter? {
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundleURL.pathExtension == "app" else { return nil }
        return SystemPageWatchNotificationCenter(center: .default)
    }

    /// At launch, before it ends, so a click that started Cra reaches `opened`.
    private init(center: NSUserNotificationCenter) {
        self.center = center
        relay = NotificationCenterRelay.install(on: center)
        relay.own = { [weak self] info in self?.opened(info) }
        relay.ownBanner = { [weak self] in !(self?.appIsActive() ?? false) }
    }

    func permission() async -> PageWatchNotificationPermission { .allowed }

    func requestPermission() async -> PageWatchNotificationPermission { .allowed }

    func post(identifier: String, title: String, body: String, userInfo: [String: String]) {
        let note = NSUserNotification()
        // The same identifier replaces the notice it names (a watch's broken notice), as UNNotificationRequest's did.
        note.identifier = identifier
        note.title = title
        note.informativeText = body
        note.soundName = NSUserNotificationDefaultSoundName
        note.userInfo = userInfo
        center.deliver(note)
    }

    /// What `cra://debug?notifications=` reads.
    var debugState: String {
        "relay \(center.delegate === relay ? "is" : "is not") the center's delegate, \(relay.debugState)"
    }
}

/// The delegate of Cra's NSUserNotificationCenter for as long as Cra runs. The center has one delegate, and Chromium sets
/// its own each time its banner service starts and clears it when the service stops (it stops once no page notification
/// is left). Its setter is replaced on the center's class, so whatever is set becomes the relay's `chromium` and the
/// relay stays the delegate: Notify Me's notifications (userInfo with `PageWatchNotifier.urlKey`) are answered here,
/// everything else goes to Chromium's delegate as if it were the center's. Chromium never sees Notify Me's: it would
/// read their missing metadata as a notification of no profile and drop the click, or count them as its own.
final class NotificationCenterRelay: NSObject, NSUserNotificationCenterDelegate, @unchecked Sendable {
    /// A click on one of Notify Me's, on the main thread.
    var own: @MainActor ([String: String]) -> Void = { _ in }
    /// Whether one of Notify Me's shows as a banner, asked on the main thread.
    var ownBanner: @MainActor () -> Bool = { true }

    private let lock = NSLock()
    private weak var chromiumDelegate: NSObject?
    private var pageNotificationsDelivered = 0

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
    static func install(on center: NSUserNotificationCenter) -> NotificationCenterRelay {
        guard let cls = object_getClass(center) else { return NotificationCenterRelay() }
        let key = ObjectIdentifier(cls)
        if let relay = relaysLock.withLock({ relays[key] }) { return relay }
        let relay = NotificationCenterRelay()
        relaysLock.withLock { relays[key] = relay }
        let selector = #selector(setter: NSUserNotificationCenter.delegate)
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

    /// The same call on Chromium's delegate, when there is one and it answers it.
    private func forward(_ selector: Selector, _ center: NSUserNotificationCenter, _ argument: AnyObject) {
        guard let chromium, chromium.responds(to: selector) else { return }
        chromium.perform(selector, with: center, with: argument)
    }

    static func isOwn(_ note: NSUserNotification) -> Bool { note.userInfo?[PageWatchNotifier.urlKey] != nil }

    var debugState: String {
        let (chromium, delivered) = lock.withLock { (chromiumDelegate, pageNotificationsDelivered) }
        return "Chromium's delegate \(chromium == nil ? "none" : "relayed"), page notifications delivered \(delivered)"
    }

    func userNotificationCenter(_ center: NSUserNotificationCenter, didActivate notification: NSUserNotification) {
        guard Self.isOwn(notification) else {
            forward(#selector(userNotificationCenter(_:didActivate:)), center, notification)
            return
        }
        let info = notification.userInfo as? [String: String] ?? [:]
        // Only the notification itself opens the page, as UNNotificationDefaultActionIdentifier did.
        guard notification.activationType == .contentsClicked else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { self.own(info) } }
    }

    func userNotificationCenter(_ center: NSUserNotificationCenter, shouldPresent notification: NSUserNotification) -> Bool {
        if Self.isOwn(notification) {
            guard Thread.isMainThread else { return true }
            return MainActor.assumeIsolated { ownBanner() }
        }
        // Chromium's answer (always yes), or the center's own rule (no banner while Cra is in front) without it.
        let selector = #selector(userNotificationCenter(_:shouldPresent:))
        guard let chromium, chromium.responds(to: selector) else { return false }
        typealias Ask = @convention(c) (AnyObject, Selector, AnyObject, AnyObject) -> Bool
        let ask = unsafeBitCast(chromium.method(for: selector), to: Ask.self)
        return ask(chromium, selector, center, notification)
    }

    func userNotificationCenter(_ center: NSUserNotificationCenter, didDeliver notification: NSUserNotification) {
        guard !Self.isOwn(notification) else { return }
        // macOS took a page's notification: the first since launch goes in cra.log, so an export says notifications work.
        let first = lock.withLock { pageNotificationsDelivered += 1; return pageNotificationsDelivered == 1 }
        if first { CraLog.note("Notifications: macOS took a page's notification") }
        forward(#selector(userNotificationCenter(_:didDeliver:)), center, notification)
    }

    // Chromium's delegate also answers these two of the center's private protocol (_NSUserNotificationCenterDelegatePrivate):
    // a Close button pressed on an alert, and notifications removed from Notification Center.
    @objc(userNotificationCenter:didDismissAlert:)
    func userNotificationCenter(_ center: NSUserNotificationCenter, didDismissAlert notification: NSUserNotification) {
        guard !Self.isOwn(notification) else { return }
        forward(#selector(userNotificationCenter(_:didDismissAlert:)), center, notification)
    }

    @objc(userNotificationCenter:didRemoveDeliveredNotifications:)
    func userNotificationCenter(_ center: NSUserNotificationCenter, didRemoveDeliveredNotifications notifications: NSArray) {
        let theirs = notifications.filter { !(($0 as? NSUserNotification).map(Self.isOwn) ?? false) }
        guard !theirs.isEmpty else { return }
        forward(#selector(userNotificationCenter(_:didRemoveDeliveredNotifications:)), center, theirs as NSArray)
    }
}

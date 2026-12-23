import Foundation

/// Chromium features Cra turns on at start for the Mac it runs on, beside the engine's own list (bridge.mm).
public enum ChromiumStartFeatures {
    /// Chrome's emergency shutoff for its own window occlusion checker (WindowOcclusionCheckerMac): with it, a page is
    /// hidden only when macOS says its window is out of sight. On macOS 27 the checker leaves windows' pages white or
    /// not drawing after a window comes forward until a resize, a tab switch or a reload (crbug.com/448103577: a macOS
    /// 27.3 user's white pages stopped 10 times out of 10 with this feature on; Chrome switches it on by field trial,
    /// which Cra doesn't get). Cra's Little Windows came up white the same way on macOS 27.2.1 (GitHub #848).
    public static let occlusionShutoff = "MacOcclusionForceShutoff"

    /// The features for a Mac on `macOSMajor` (26, 27, …). macOS 26 draws as it should with the checker, which also
    /// saves the work of pages fully covered by Cra's own windows, so it keeps it.
    public static func enabled(macOSMajor: Int) -> [String] {
        macOSMajor >= 27 ? [occlusionShutoff] : []
    }

    /// Chrome's switch for sharing a screen or a window through macOS's own picker (SCContentSharingPicker) instead of
    /// Chrome's dialog of thumbnails. macOS counts the pick as the user's permission for that one share, so no Screen
    /// Recording permission is asked for, which a work Mac's management can forbid (GitHub #1194). Chrome turns it on
    /// by field trial, which Cra doesn't get; Chromium uses the picker only on macOS 15 and later, where it exists
    /// without recurring permission prompts. Sharing a tab still goes through Chrome's own prompt.
    public static let nativeSharePicker = "UseSCContentSharingPicker"

    /// Every feature Cra starts Chromium with on `macOSMajor`: `enabled(macOSMajor:)`'s, then macOS's share picker
    /// from Sequoia.
    public static func all(macOSMajor: Int) -> [String] {
        enabled(macOSMajor: macOSMajor) + (macOSMajor >= 15 ? [nativeSharePicker] : [])
    }

    /// Cra's engine switch (cra-notifications-modern-client.patch) that posts page banners from Cra's process through
    /// UNUserNotificationCenter, as Notify Me does. macOS keeps an app on one kind of notification client, and once
    /// 0.1.65–0.1.67 had used UNUserNotificationCenter it refused Chromium's NSUserNotificationCenter banners on that
    /// Mac for good, so no page could notify (GitHub #1310).
    public static let modernNotifications = "CraModernNotifications"

    /// What Cra hands the engine at start: `all(macOSMajor:)`, then page banners on UNUserNotificationCenter on every
    /// Mac, so Cra's process is one modern notification client everywhere.
    public static func atStart(macOSMajor: Int) -> [String] {
        all(macOSMajor: macOSMajor) + [modernNotifications]
    }

    /// `atStart(macOSMajor:)` for a process that may not be able to use UNUserNotificationCenter
    /// (`notificationCenterUsable(bundleIdentifier:bundlePath:)`): without it, page banners stay on Chromium's older
    /// center, which does nothing there. The engine asked for UNUserNotificationCenter as Cra started, and macOS
    /// raised an exception that ended Cra, at every launch (crash-notifications-no-bundle-id).
    public static func atStart(macOSMajor: Int, notificationCenterUsable: Bool) -> [String] {
        notificationCenterUsable ? atStart(macOSMajor: macOSMajor) : all(macOSMajor: macOSMajor)
    }

    /// Chrome's switch that posts an installed site's notifications from its own launcher in Applications ▸ Cra Apps
    /// (the app shim), so macOS shows them under the site's icon and name, as Chrome's and Safari's web apps do, instead
    /// of Cra's icon with the site's host under the title (GitHub #2071). Off by default in Chromium 159; Chrome turns
    /// it on by field trial, which Cra doesn't get. The launcher asks macOS for permission under its own bundle
    /// identifier when the site is allowed to notify in its window; until macOS has answered, and when the launcher
    /// can't be reached, the notification falls back to Cra's own, as before.
    public static let webAppNotifications = "AppShimNotificationAttribution"

    /// What Cra hands the engine: `atStart(macOSMajor:notificationCenterUsable:)`, then installed sites' notifications
    /// from their launchers. A launcher is a process and a bundle of its own, so whether Cra's process can use
    /// UNUserNotificationCenter doesn't decide it.
    public static func forEngine(macOSMajor: Int, notificationCenterUsable: Bool) -> [String] {
        atStart(macOSMajor: macOSMajor, notificationCenterUsable: notificationCenterUsable) + [webAppNotifications]
    }

    /// Chromium's background WebGL and OffscreenCanvas memory switches (reclaiming backbuffers and unused WebGL
    /// buffers when tabs go hidden and propagating hidden visibility to OffscreenCanvas workers). Off by default in
    /// Chromium 159 source without field trials.
    public static let backgroundWebGLMemory = [
        "WebGLDeleteBuffersInBackground",
        "WebGLDiscardBackBuffer",
        "OffscreenCanvasPropagateVisibility",
    ]

    /// Chromium's switches that raise an extension's service worker while it runs, a popup's page until it shows, and any
    /// tab's page while it loads. Without them Chromium runs extension processes at background priority, and on a busy
    /// Mac Dashlane's popup took about 5 s to open (crbug.com/549552319, GitHub #2499). Off by default in Chromium 159.
    public static let extensionPriority = [
        "ExtensionServiceWorkerVoter",
        "PMLoadingPageVoterV2",
        "PMWithheldFromViewVoter",
    ]

    /// Full feature set Cra passes to the engine at launch.
    public static func launch(macOSMajor: Int, notificationCenterUsable: Bool) -> [String] {
        forEngine(macOSMajor: macOSMajor, notificationCenterUsable: notificationCenterUsable) + backgroundWebGLMemory
            + extensionPriority
    }

    /// Whether this process can ask for UNUserNotificationCenter. macOS raises an NSInternalInconsistencyException,
    /// which ends the app, unless the main bundle is an app with an identifier it can read: Cra's Info.plist unreadable
    /// (an app copied in by another account, without read access for this one), or a Cra binary run outside its app.
    public static func notificationCenterUsable(bundleIdentifier: String?, bundlePath: String) -> Bool {
        guard let bundleIdentifier, !bundleIdentifier.isEmpty else { return false }
        return (bundlePath as NSString).pathExtension == "app"
    }

    /// The macOS major version a scenario says it is (`CRA_MACOS_MAJOR`), else the Mac's own.
    public static func macOSMajor(environment: [String: String], actual: Int) -> Int {
        environment["CRA_MACOS_MAJOR"].flatMap { Int($0) } ?? actual
    }

    /// The major version in `kern.osproductversion` ("27.2.1" → 27), which Chromium reads too (base::mac::MacOSVersion):
    /// an app linked against an older SDK is told "16" for macOS 26 by other APIs.
    public static func major(productVersion: String) -> Int? {
        productVersion.split(separator: ".").first.flatMap { Int($0) }
    }
}

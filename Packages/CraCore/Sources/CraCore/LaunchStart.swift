import Foundation

/// Settings ▸ Advanced "When opening Cra, start on a new tab" (X DM 7 Nov 2026, not in Arc, which
/// always opens on the tab in use last). On, the window in front opens with no tab selected and
/// the command bar ready for a new one, as ⌘T makes it; the sidebar keeps every tab.
public enum LaunchStart {
    /// Why this process started.
    public enum Launch: Equatable, Sendable {
        /// The user opened Cra: the Dock, Finder, Spotlight, a login item, Restart to Update.
        case opened
        /// To open a link or file from another app: its tab is what the window shows.
        case forLink
        /// Cra restarted itself into an update while the user was away: the session goes on.
        case automaticUpdate
        /// First launch: onboarding comes first.
        case firstRun
        /// A site installed as an app was opened while Cra was quit, and its launcher started Cra to run it (#2072).
        case forWebApp
        /// Chromium was started in headless mode (`--headless` / `--headless=*`): no onboarding, no windows, no Dock icon.
        case headless
    }

    /// Whether the browser windows come up as the launch ends. Not for a web app's launch: Safari's and Chrome's web
    /// apps open only the app's window, and Cra's windows wait, hidden, until Cra itself is asked for (its Dock icon,
    /// ⌘⇥, a link that opens in Cra). Nor for a headless Chromium launch, which never shows Cra's UI.
    public static func showsBrowserWindows(_ launch: Launch) -> Bool { launch != .forWebApp && launch != .headless }

    /// Whether this launch holds its browser windows back only while waiting for an installed web app's window
    /// (and quits after `WebAppLaunch.waitForItsApp` if none opens). Headless launches keep no windows either,
    /// but must never be terminated by that timer.
    public static func waitsForWebApp(_ launch: Launch) -> Bool { launch == .forWebApp }

    public static func startsOnNewTab(enabled: Bool, launch: Launch) -> Bool {
        enabled && launch == .opened
    }

    /// The order matters: a first run that came with a link still runs onboarding, and an update
    /// restart can't have brought a link with it.
    /// `launch(firstRun:automaticUpdate:withLinks:)`, then a web app's launch (WebAppLaunch.startedByLauncher): a link
    /// that came with it still shows its tab.
    public static func launch(firstRun: Bool, automaticUpdate: Bool, withLinks: Bool, byWebApp: Bool,
                              headless: Bool) -> Launch {
        if headless { return .headless }
        return launch(firstRun: firstRun, automaticUpdate: automaticUpdate, withLinks: withLinks, byWebApp: byWebApp)
    }

    public static func launch(firstRun: Bool, automaticUpdate: Bool, withLinks: Bool, byWebApp: Bool) -> Launch {
        let other = launch(firstRun: firstRun, automaticUpdate: automaticUpdate, withLinks: withLinks)
        return byWebApp && other == .opened ? .forWebApp : other
    }

    public static func launch(firstRun: Bool, automaticUpdate: Bool, withLinks: Bool) -> Launch {
        if firstRun { return .firstRun }
        if automaticUpdate { return .automaticUpdate }
        if withLinks { return .forLink }
        return .opened
    }
}

/// Holds media playback suspended on pages restored during an unattended automatic update restart (#2298).
/// Chromium blocks autoplay without a user gesture via `--autoplay-policy=document-user-activation-required`,
/// whereas WebKit has no matching default and treats Cra's own `evaluateJavaScript` probes as user gestures.
public struct LaunchMediaGuard: Equatable, Sendable {
    public private(set) var isArmed: Bool

    public init(launch: LaunchStart.Launch) {
        isArmed = launch == .automaticUpdate
    }

    public func suspendsNewPage(resuming: Bool, appIsActive: Bool) -> Bool {
        isArmed && !resuming && !appIsActive
    }

    public mutating func appBecameActive() {
        isArmed = false
    }
}

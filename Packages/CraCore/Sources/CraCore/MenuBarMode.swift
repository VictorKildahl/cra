import Foundation

/// Settings ▸ Advanced ▸ "Keep Cra in the menu bar" (GitHub #231, not in Arc, where ⌘Q quits):
/// ⌘Q closes the pages and windows as a quit would, but Cra keeps running behind a menu bar item,
/// so ⌥⌘N from any app opens a Little Window without waiting for Chromium to start.
public enum MenuBarMode {
    /// Where a quit came from.
    public enum QuitSource: Equatable, Sendable {
        /// Cra ▸ Quit Cra, or ⌘Q.
        case appMenu
        /// Quit Cra in the menu bar item's menu: the way out of the menu bar.
        case menuBarItem
        /// A quit Apple Event: logout, restart, shutdown, a script, a newer copy of Cra replacing this one.
        case appleEvent
        /// Quit in the Dock icon's menu: the Dock's quit Apple Event, which says it came from the Dock and gives no
        /// reason (logout, restart and shutdown give theirs, #2334).
        case dock
        /// The last window of the installed sites' apps closed while Cra ran only for them (#2334).
        case appsClosed
        /// Restarting into an update or another page engine.
        case relaunch
        /// A Cra an agent's bridge opened, quitting once no agent is connected (MCPAutoQuit). It is hidden, so it never
        /// asks: it doesn't quit while a download runs or a dialog is open.
        case agentsDone
    }

    public enum QuitOutcome: Equatable, Sendable {
        case quit
        case stayInMenuBar
        /// The browser goes, Cra keeps running with no Dock icon for the installed sites' apps still open, and quits
        /// once their last window closes (#2334).
        case stayForApps
    }

    /// Only Cra's own Quit stays in the menu bar: macOS logging out, a script or the updater
    /// must get a real quit, and the menu bar item's Quit is how the user asks for one.
    ///
    /// The installed sites' apps (Discussion #470) run inside Cra, as Chrome's do in Chrome, but they are apps of their
    /// own to the person using them, as Safari's web apps are: quitting Cra leaves an app that is open running (#2334,
    /// Victor's choice). So a quit the person gives Cra (⌘Q, Cra ▸ Quit, the Dock icon's Quit) while an app is open
    /// puts the browser away and Cra stays for the apps; so does the quit of a Cra an agent's bridge opened. The menu
    /// bar's own staying wins: Cra stays there anyway. A logout, a script, the updater, a newer copy of Cra and the
    /// menu bar item's Quit still quit, apps and all.
    public static func outcome(enabled: Bool, source: QuitSource, appsOpen: Bool = false) -> QuitOutcome {
        if enabled && source == .appMenu { return .stayInMenuBar }
        switch source {
        case .appMenu, .dock, .agentsDone: return appsOpen ? .stayForApps : .quit
        case .appleEvent, .menuBarItem, .relaunch, .appsClosed: return .quit
        }
    }

    /// The quit Apple Event's source: the Dock's Quit says it came from the Dock (the sender's bundle identifier) and
    /// gives no reason; logout, restart and shutdown give one (keyAEQuitReason), and a newer copy of Cra or a script
    /// comes from another app.
    public static func appleEventSource(senderBundleID: String?, hasQuitReason: Bool) -> QuitSource {
        senderBundleID == "com.apple.dock" && !hasQuitReason ? .dock : .appleEvent
    }

    /// When the open apps change, whether Cra now quits for real: none is left, and Cra was there only for them, either
    /// staying after a quit (`stayingForApps`) or started by an app's launcher with its browser windows still held
    /// back (#2072), unless "Keep Cra in the menu bar" (`keepInMenuBar`) wants it there, its menu bar item in sight. A
    /// window of Cra's own on screen (a Little Window a link from an app opened, Settings) keeps it.
    public static func quitsWhenAppsClose(appsOpen: Int, stayingForApps: Bool, heldBackForApp: Bool, windowsOpen: Bool,
                                          keepInMenuBar: Bool = false) -> Bool {
        appsOpen == 0 && (stayingForApps || (heldBackForApp && !keepInMenuBar)) && !windowsOpen
    }

    /// Cra has a Dock icon unless it was put in the menu bar and nothing of it is on screen. A
    /// Little Window from ⌥⌘N or Settings from the menu bar item bring the icon back while open,
    /// as any app's window would; closing the last one puts Cra back in the menu bar.
    public static func showsInDock(inMenuBar: Bool, windowsOpen: Bool) -> Bool {
        !inMenuBar || windowsOpen
    }

    /// Whether Cra starts with a Dock icon: not when an installed site's app launcher started it (#2072). Safari's web
    /// apps run with no browser in the Dock, and so do Cra's until Cra itself is opened (#2334).
    public static func showsInDockAtLaunch(startedByAppLauncher: Bool) -> Bool { !startedByAppLauncher }

    public enum WindowKind: Equatable, Sendable { case normal, blank, incognito }

    public struct Window: Equatable, Sendable {
        public var id: UUID
        public var kind: WindowKind
        public init(id: UUID, kind: WindowKind) {
            self.id = id
            self.kind = kind
        }
    }

    /// What ⌘Q does to the browser windows when Cra stays: the ones a relaunch would bring back are
    /// put away (`keep`, opened again together), the rest close (`close`). Incognito windows always
    /// close, ending their session as a quit does. With "restore windows from previous session"
    /// off, only the window in use last is kept, or a normal one when that was a Blank Window
    /// (SidebarStore.keepOnlyActiveWindow).
    public static func windowsOnQuit(_ windows: [Window], active: UUID?, restoreWindows: Bool) -> (keep: [UUID], close: [UUID]) {
        let kept: [Window]
        if restoreWindows {
            kept = windows.filter { $0.kind != .incognito }
        } else {
            let one = windows.first { $0.id == active && $0.kind == .normal } ?? windows.first { $0.kind == .normal }
                ?? windows.first { $0.kind != .incognito }
            kept = one.map { [$0] } ?? []
        }
        let keep = kept.map(\.id)
        return (keep, windows.map(\.id).filter { !keep.contains($0) })
    }
}

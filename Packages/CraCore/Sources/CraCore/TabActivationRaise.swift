import Foundation

/// What comes forward when a tab asks to be brought to the front: an extension's
/// `chrome.tabs.update(id, {active: true})` (SwitchyOmega's Options focusing its settings tab,
/// GitHub #38), or the page itself (`window.focus()` after a click on its notification).
/// The tab is always selected in the browser window that holds its page; this decides whether
/// that window, and Cra, come forward too.
public enum TabActivationRaise {
    public enum Outcome: Equatable, Sendable {
        /// Only the tab is selected; every window stays where it is.
        case none
        /// The tab's window comes forward and becomes key.
        case window
        /// The window comes forward and Cra becomes the active app.
        case windowAndApp
    }

    /// `appActive`: Cra is the active app. `windowIsKey`: the tab's window (or one of its
    /// panels) has the keyboard. `anotherBrowserWindowIsKey`: a different browser window has it.
    /// In headless mode (`--headless` / `--headless=*`), CDP `Target.activateTarget` and
    /// `Page.bringToFront` must never show a window or activate the app.
    /// `agentKeepsBehind`: an agent is working in this tab out of the user's sight with agent
    /// tabs kept behind, so neither its window nor Cra comes forward.
    public static func outcome(byPage: Bool, appActive: Bool, windowIsKey: Bool, anotherBrowserWindowIsKey: Bool,
                               headless: Bool = false, agentKeepsBehind: Bool = false) -> Outcome {
        if headless || agentKeepsBehind { return .none }
        if byPage { return .windowAndApp }
        // Another browser window in use keeps its place in front (#239): a window behind it, on
        // another monitor under someone else's app, came up on every tab switch.
        return appActive && !windowIsKey && !anotherBrowserWindowIsKey ? .window : .none
    }

    /// Whether a tab a page or an extension just opened brings Cra forward from behind another app, as Chrome's would: a
    /// click on a page's notification that calls `window.open`, an extension's shortcut that works everywhere. Chromium's
    /// own window, which nobody sees, never does it (#2714). Not for a tab opened behind, nor for one an agent's click opened,
    /// and never in headless mode (#2658).
    public static func newTabBringsCraForward(behind: Bool, appActive: Bool, openedByAgent: Bool, headless: Bool) -> Bool {
        !behind && !appActive && !openedByAgent && !headless
    }
}

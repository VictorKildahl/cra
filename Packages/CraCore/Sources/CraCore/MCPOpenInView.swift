import Foundation

/// Settings ▸ AI ▸ Agents ▸ Show what agents do (#1557): with it on, a page an agent opens is a sidebar tab, in front of the
/// user or behind the tab they are on, not a hidden page. Off, agents open pages as they ask, out of the user's way.
public enum MCPOpenInView {
    public struct Open: Equatable, Sendable {
        public var windowless: Bool
        public var select: Bool
        /// Cra comes to the front of the other apps.
        public var activate: Bool
        public init(windowless: Bool, select: Bool, activate: Bool = false) {
            self.windowless = windowless; self.select = select; self.activate = activate
        }
    }

    /// How tab_open opens a page an agent asked for. A clean page (an empty profile of the agent's own) has no sidebar
    /// to be in, so it stays windowless even then. `behind`: the user stays on their tab and in their app, also when the
    /// agent asked for the front.
    public static func open(windowless: Bool, select: Bool, clean: Bool, activate: Bool = false, showsWork: Bool,
                            behind: Bool = false) -> Open {
        guard showsWork, !(windowless && clean) else { return Open(windowless: windowless, select: select, activate: activate) }
        return Open(windowless: false, select: !behind, activate: activate && !behind)
    }

    /// True when the agent asked for a windowless tab and Show what agents do put it in the sidebar instead.
    public static func redirectedFromWindowless(askedWindowless: Bool, opened: Open) -> Bool {
        askedWindowless && !opened.windowless
    }

    /// Whether a tab that a page opens in front (a target=_blank link, window.open) opens behind instead: an agent works in
    /// that page, out of the user's sight, and the user keeps agents' tabs behind. On screen, the click may be the user's own.
    public static func keepsPagesTabBehind(showsWork: Bool, behind: Bool, agentWorksInPage: Bool, pageOnScreen: Bool) -> Bool {
        showsWork && behind && agentWorksInPage && !pageOnScreen
    }

    /// Whether an activation request (`window.focus()`, `popup.focus()`, `chrome.tabs.update(active: true)`) for `tab`
    /// stays behind instead of selecting the tab or bringing Cra forward: true when `tab` is off screen and either `tab`
    /// itself or a live off-screen opener in its opener chain is being worked in by an agent, unless Show what agents do
    /// is explicitly set to In front (`showsWork && !behind`).
    public static func keepsActivationBehind<ID: Hashable>(
        for tab: ID,
        showsWork: Bool,
        behind: Bool,
        agentWorksInPage: (ID) -> Bool,
        pageOnScreen: (ID) -> Bool,
        opener: (ID) -> ID?
    ) -> Bool {
        guard !showsWork || behind, !pageOnScreen(tab) else { return false }
        var current: ID? = tab
        var visited: Set<ID> = []
        while let id = current, visited.insert(id).inserted {
            if agentWorksInPage(id) && !pageOnScreen(id) { return true }
            current = opener(id)
        }
        return false
    }

    /// tab_open's `shownToUser`: why the page isn't where the agent asked.
    public static func note(behind: Bool) -> String {
        let setting = "The user's setting (Settings ▸ AI ▸ Agents ▸ Show what agents do)"
        return behind
            ? "\(setting) opens agents' pages as tabs behind the one they are on. Work in it there; tab_show only when they need to see it."
            : "\(setting) opens agents' pages in front of them."
    }
}

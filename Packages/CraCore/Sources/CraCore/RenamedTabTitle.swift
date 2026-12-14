/// A pinned tab or Favorite you renamed keeps its name wherever you browse in it, as in Arc (GitHub #1560: the reporter
/// checked Arc does the same). With Settings ▸ Tabs & Links ▸ Behavior ▸ "Renamed pinned tabs show the page you're on"
/// (Cra's own, off by default) its row shows the title of the page it's on while it's away from its pinned page, and
/// its name again once it's back. A renamed Today tab always keeps its name: its saved address is only where it opened.
public enum RenamedTabTitle {
    /// Whether the row shows the page's title instead of the name given to the tab.
    public static func showsPage(enabled: Bool, renamed: Bool, pinned: Bool, navigatedAway: Bool) -> Bool {
        enabled && renamed && pinned && navigatedAway
    }
}

extension SidebarItem {
    /// What the row shows when the tab has no name of its own: the page's title (the error page's while it shows),
    /// else its host.
    public var pageTitle: String {
        var page = self
        page.title = nil
        return page.displayTitle
    }
}

import Foundation

// Apart from MobileTabs.swift, which harnesses compile on its own, because it needs MobileSuggestions.
extension MobileTabsDocument {
    /// The open tab to switch to for a pinned site picked in the new tab drawer, rather than
    /// opening it again (asked for on 30 Nov 2026): the one showing `url` as the same page,
    /// whatever its scheme, `www.`, host case, trailing slash, fragment or default port (80 or 443)
    /// (`MobileSuggestions.pageKey`, as the drawer's recent tabs match); another port is another page.
    /// It chooses the most recently picked of several. None when the page
    /// on screen shows it, which gets a new tab of its own, nor across private and ordinary tabs:
    /// a private drawer reaches only private tabs, an ordinary one only the row.
    public func tabToSwitchTo(forPinned url: String, incognito: Bool) -> MobileTab? {
        let page = MobileSuggestions.pageKey(url)
        let showing = tabs.filter { $0.isIncognito == incognito && MobileSuggestions.pageKey($0.url) == page }
        guard !showing.contains(where: { $0.id == selected }) else { return nil }
        return showing.max { $0.lastPicked < $1.lastPicked }
    }
}

import Foundation

/// Settings ▸ General ▸ "Reset pinned tabs when Cra opens" (Cra's own, not in Arc: Zen's "restore pinned tabs to their
/// pinned URL on startup", asked on X by @NandiyaLive, Victor 5 Dec 2026). Off by default: Arc keeps each pinned tab on
/// the page it was left on. On, as the sidebar loads at launch, every pinned tab and Favorite away from its pinned page
/// goes back there (TabData.returnHome, what Reset Pinned Tab does), in folders too. Its saved back and forward list then
/// no longer ends where the tab is, so the page starts fresh on its pinned URL (PageHistory.restores). Today's tabs and
/// a live folder's tabs, which follow their folder, stay as they are.
public enum PinnedLaunchReset {
    /// The tabs of `items` (a sidebar's) that the reset changes, as they are after it.
    public static func reset(_ items: [SidebarItem]) -> [SidebarItem] {
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func pinned(_ item: SidebarItem) -> Bool {
            var parent = item.parentID, seen = Set<UUID>()
            while let id = parent, seen.insert(id).inserted, let p = byID[id] {
                if case .container(let kind) = p.data {
                    switch kind {
                    case .pinned, .favorites: return true
                    case .today: return false
                    }
                }
                parent = p.parentID
            }
            return false
        }
        return items.compactMap { item in
            guard var t = item.tab, t.liveItemURL == nil, t.url != t.savedURL, !t.savedURL.isEmpty, pinned(item) else { return nil }
            t.returnHome()
            var reset = item
            reset.data = .tab(t)
            return reset
        }
    }
}

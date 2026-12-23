import Foundation

/// Decides whether a sidebar row's displayed icons depend on any key in a `FaviconCache` update.
public enum SidebarFaviconMatch {
    public static func keyMatches(_ key: String?, changed: Set<String>) -> Bool {
        guard let key else { return false }
        return FaviconKey.chain(of: key).contains { changed.contains($0) }
    }

    public static func rowMatches(
        item: SidebarItem,
        pinned: Bool,
        peekBadgeIconKey: String?,
        folderCards: Bool,
        siteIconsOnFolders: Bool,
        changed: Set<String>,
        lookup: (UUID) -> SidebarItem?,
        children: (UUID) -> [SidebarItem]
    ) -> Bool {
        if let tab = item.tab {
            if keyMatches(tab.iconKey, changed: changed) { return true }
            if pinned && tab.url != tab.savedURL && !tab.savedURL.isEmpty,
               keyMatches(tab.customIconKey ?? FaviconKey.sectionKey(for: tab.savedURL), changed: changed) {
                return true
            }
            if keyMatches(peekBadgeIconKey, changed: changed) { return true }
            return false
        }
        if item.isFolder && !item.isTabGroup {
            switch GroupIcon.shown(item, item: lookup, cards: folderCards, siteIcons: siteIconsOnFolders) {
            case .picked(let key): return keyMatches(key, changed: changed)
            case .tab(_, let key): return keyMatches(key, changed: changed)
            case .maker, .easel, .folder, .empty: return false
            }
        }
        if item.isSplit {
            return children(item.id).contains { $0.isTab && keyMatches($0.tab?.iconKey, changed: changed) }
        }
        return false
    }
}

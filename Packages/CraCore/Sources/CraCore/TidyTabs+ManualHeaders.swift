import Foundation

extension TidyTabs {
    /// A manual header holds only loose tabs from one Today section, in sidebar order.
    public static func headerTabs(_ picks: [UUID], today: SidebarItem, item: (UUID) -> SidebarItem?) -> [UUID]? {
        guard case .today = today.container, !picks.isEmpty else { return nil }
        let selected = Set(picks)
        guard selected.allSatisfy({ id in
            guard let tab = item(id) else { return false }
            return tab.isTab && tab.parentID == today.id && today.children.contains(id)
        }) else { return nil }

        return today.children.filter { selected.contains($0) }
    }
}

import CraEngine
import Foundation

/// Tab groups an extension makes in the engine (chrome.tabs.group: Claude in Chrome's, while it works) as groups in the
/// sidebar on Open folders on cards. CraCore's `EngineTabGroup` decides where a group goes and what a later change from
/// the engine does to it; this applies that to the store. The engine's group ids live here, in memory only, so after a
/// relaunch a group shown before is the person's, and keeps only its extension's icon (GroupIcon). Nothing goes back to
/// the engine: a rename, a color or a tab the person drags in or out stays in Cra's sidebar.
@MainActor
final class EngineTabGroups {
    static let shared = EngineTabGroups()

    /// The sidebar group shown for each engine group, by the engine's group id.
    private var links: [String: EngineTabGroup.Link] = [:]
    private var store: SidebarStore?
    private var tabID: (CraBrowser) -> UUID? = { _ in nil }
    private var hasPage: (UUID) -> Bool = { _ in false }
    /// Whether the engine tells of its groups: one built with the bridge's tab group handler, not an older one.
    private(set) var engineHasHandler = false

    /// Hears of the engine's groups where the engine tells of them. `tabID` finds a page's tab, and `hasPage` says
    /// whether a tab still has its page. On an engine without the handler nothing calls `changed`.
    func install(store: SidebarStore, tabID: @escaping (CraBrowser) -> UUID?, hasPage: @escaping (UUID) -> Bool) {
        self.store = store
        self.tabID = tabID
        self.hasPage = hasPage
        guard CraEngineRuntime.responds(to: #selector(CraEngineRuntime.setExtensionTabGroupHandler(_:))) else { return }
        engineHasHandler = true
        CraEngineRuntime.setExtensionTabGroupHandler { id, title, color, pages in
            MainActor.assumeIsolated {
                let groups = EngineTabGroups.shared
                groups.changed(id, EngineTabGroup.Event(title: title, color: color, tabs: pages.compactMap(groups.tabID),
                                                        maker: Self.maker(of: id)))
            }
        }
    }

    /// The id of the extension that made the engine group `id`: nil once the group closed, and on an engine built before
    /// -10, which doesn't note it.
    private static func maker(of id: String) -> String? {
        guard CraEngineRuntime.responds(to: #selector(CraEngineRuntime.extensionThatMadeTabGroup(_:))) else { return nil }
        return CraEngineRuntime.extensionThatMadeTabGroup(id)
    }

    /// The engine group `id` changed, or closed when `event` has no tabs. cra://debug?engineGroup= calls it as the
    /// engine's handler does.
    func changed(_ id: String, _ event: EngineTabGroup.Event) {
        guard let store else { return }
        let item: (UUID) -> SidebarItem? = { store.item($0) }
        let cards = store.settings.folderCards
        guard let link = links[id] else {
            let titles: (UUID) -> Set<String> = { sid in
                Set(store.items.values.compactMap { $0.isFolder && store.spaceID(ofItem: $0.id) == sid ? $0.title : nil })
            }
            guard let made = EngineTabGroup.make(event, cards: cards, item: item, takesGroups: { !store.isStandalone(space: $0) },
                                                 folderTitles: titles) else { return }
            let group = store.createFolder(named: made.name, in: made.parent, index: made.index).id
            store.setGroupColor(made.color, for: group)
            store.setGroupMaker(made.maker, for: group)
            store.moveItems(made.tabs, to: group, index: nil)
            var linked = made.link(group: group, event: event)
            // As the store saved them, so the next change tells the person's name and color from Cra's.
            linked.title = store.item(group)?.title
            linked.color = store.item(group)?.groupColor
            links[id] = linked
            return
        }
        let update = EngineTabGroup.update(event, link: link, cards: cards, item: item, hasPage: hasPage)
        var after = update.link
        if let name = update.rename {
            store.rename(link.group, to: name)
            after?.title = store.item(link.group)?.title
        }
        if let color = update.recolor {
            store.setGroupColor(color, for: link.group)
            after?.color = store.item(link.group)?.groupColor
        }
        if let parent = store.item(link.group)?.parentID, var at = store.item(parent)?.children.firstIndex(of: link.group) {
            for t in update.moveOut {
                at += 1
                store.moveItem(t, to: parent, index: at)
            }
        }
        if !update.moveIn.isEmpty { store.moveItems(update.moveIn, to: link.group, index: nil) }
        // The engine's group closed: what the sidebar group still holds stays loose in its place, as chrome.tabs.ungroup
        // of every tab leaves the tabs in Chrome.
        if update.separate { store.separateTabs(link.group) }
        links[id] = after
    }

    /// For cra://debug?engineGroups=: "handler=yes|no", then each engine group shown, "<name> color=<color>
    /// in=<section or group>[<index>] tabs=<title>,…", sorted, " | " between, or "none".
    func readout() -> String {
        let handler = "handler=\(engineHasHandler ? "yes" : "no")"
        guard let store else { return "\(handler) no store" }
        let rows = links.values.map { link -> String in
            guard let group = store.item(link.group), let parent = group.parentID.flatMap(store.item) else { return "removed" }
            let section: String
            switch parent.container {
            case .today?: section = "today"
            case .pinned?: section = "pinned"
            case .favorites?: section = "favorites"
            case nil: section = parent.displayTitle
            }
            let index = parent.children.firstIndex(of: group.id) ?? -1
            let tabs = group.children.compactMap(store.item).map(\.displayTitle).joined(separator: ",")
            return "\(group.displayTitle) color=\((group.groupColor ?? .neutral).rawValue) in=\(section)[\(index)] tabs=\(tabs)"
        }
        return "\(handler) " + (rows.isEmpty ? "none" : rows.sorted().joined(separator: " | "))
    }
}
